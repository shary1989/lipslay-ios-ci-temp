import SwiftUI
import UIKit
import AVFoundation
import AVKit
import PhotosUI

// MARK: - LOCK-151..LOCK-171 Driver Reel Media Quality & Video Detection Helper
enum DriverReelMediaHelper {
    static func upgradeReelImageUrlToMaxQuality(_ rawUrl: String) -> String {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        var upgraded = trimmed.replacingOccurrences(of: "http://", with: "https://")
        if upgraded.contains("unsplash.com") || upgraded.contains("images.pexels.com") || upgraded.contains("lipslay.com") {
            upgraded = upgraded.replacingOccurrences(of: "w=400", with: "w=1440")
                .replacingOccurrences(of: "w=600", with: "w=1440")
                .replacingOccurrences(of: "w=800", with: "w=1440")
                .replacingOccurrences(of: "q=60", with: "q=95")
                .replacingOccurrences(of: "q=75", with: "q=95")
                .replacingOccurrences(of: "q=80", with: "q=95")
        }
        return upgraded
    }

    static func isReelVideoMedia(_ rawUrl: String, mediaType: String = "") -> Bool {
        let lower = rawUrl.lowercased()
        let lowerType = mediaType.lowercased()
        if lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg") || lower.hasSuffix(".png") || lower.hasSuffix(".webp") || lower.contains("staff-images") {
            return false
        }
        if lowerType == "video" || lower.hasSuffix(".mp4") || lower.hasSuffix(".mov") || lower.hasSuffix(".m3u8") {
            return true
        }
        return false
    }
}

// MARK: - Adult & Explicit Text Safety Filter (`LOCK-171` UGC Safety)
enum DriverReelAdultFilter {
    private static let blockedTerms: [String] = [
        "porn", "xxx", "nsfw", "onlyfans", "nude", "nudes", "sex video",
        "escort", "stripper", "camgirl", "erotic", "18+ explicit", "hardcore"
    ]

    static func isCleanText(_ raw: String) -> Bool {
        let lower = raw.lowercased()
        for term in blockedTerms {
            if lower.contains(term) {
                return false
            }
        }
        return true
    }
}

// MARK: - Looping Full-Bleed Cached AVPlayer Layer (`DriverVideoCacheManager`)
private struct DriverCachedReelVideoLayer: UIViewRepresentable {
    let player: AVPlayer

    final class PlayerContainerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> PlayerContainerView {
        let v = PlayerContainerView()
        v.backgroundColor = .black
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspectFill
        return v
    }

    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }
}

// MARK: - Selected Music Track Model for Reel Studio
struct DriverSelectedMusicTrack: Equatable {
    let id: String
    let title: String
    let artist: String
    let audioUrl: String
}

// MARK: - Full-Screen Vertical Paging Reels View (`LOCK-171` Phase 2)
struct DriverReelsView: View {
    var isTabActive: Bool = true

    @EnvironmentObject private var session: DriverSessionStore
    @ObservedObject private var voipManager = DriverVoipCallManager.shared
    @Environment(\.scenePhase) private var scenePhase

    @State private var reels: [DriverJSON] = []
    @State private var selectedFeedTab: String = "for_you" // "for_you" | "following"
    @State private var isHdEnabled: Bool = true
    @State private var currentFeedPage: Int = 1
    @State private var canLoadMorePages: Bool = true
    @State private var isLoadingMore: Bool = false
    @State private var currentPageId: Int?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var likedIds: Set<Int> = []
    @State private var savedIds: Set<Int> = Set(UserDefaults.standard.array(forKey: "driver_saved_reel_ids") as? [Int] ?? [])
    @State private var followedUserIds: Set<Int> = []
    @State private var blockedUserIds: Set<Int> = Set(UserDefaults.standard.array(forKey: "driver_blocked_user_ids") as? [Int] ?? [])
    @State private var reportedReelIds: Set<Int> = []
    @State private var moderationBanner: String?
    @State private var isMuted: Bool = false
    @State private var activeCommentReelId: Int?
    @State private var activeGiftReel: DriverJSON?
    @State private var activeChat: DriverQuickChatTarget?
    @State private var openingChatReelId: Int?
    @State private var studioInitialTab: Int = 0
    @State private var showStudioSheet = false
    @State private var showMusicSearchSheet = false
    @State private var showLiveBroadcastSheet = false
    @State private var selectedMusicTrack: DriverSelectedMusicTrack? = nil

    private var isAnyOverlayOpen: Bool {
        showStudioSheet || showMusicSearchSheet || showLiveBroadcastSheet || activeCommentReelId != nil || activeGiftReel != nil || activeChat != nil
    }

    private var visibleReels: [DriverJSON] {
        reels.filter { r in
            let rid = r.int("id")
            let uid = r.int("user_id") > 0 ? r.int("user_id") : (r.object("user")?.int("id") ?? 0)
            if rid > 0 && reportedReelIds.contains(rid) { return false }
            if uid > 0 && blockedUserIds.contains(uid) { return false }
            let cap = r.string("caption", fallback: r.string("title"))
            if !DriverReelAdultFilter.isCleanText(cap) { return false }
            if selectedFeedTab == "following" {
                let isF = followedUserIds.contains(uid) || r.bool("is_following")
                if !isF && uid != session.userId { return false }
            }
            return true
        }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                Color.black.ignoresSafeArea()

                if isLoading && visibleReels.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView()
                            .tint(.white)
                        Text("Loading Lipslay Reels…")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if visibleReels.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "play.rectangle.fill")
                            .font(.system(size: 48))
                            .foregroundStyle(DriverPalette.coral)
                        Text("No Reels Available")
                            .font(.headline)
                            .foregroundStyle(.white)
                        Text(errorMessage ?? "Pull to refresh or publish the first fleet reel from Studio.")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.72))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 36)
                        HStack(spacing: 12) {
                            Button("Refresh") {
                                loadReels()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(DriverPalette.navBlue)

                            Button("+ Create Reel") {
                                studioInitialTab = 0
                                showStudioSheet = true
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(DriverPalette.coral)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    GeometryReader { geo in
                        ScrollView(.vertical, showsIndicators: false) {
                            LazyVStack(spacing: 0) {
                                ForEach(driverStableRows(visibleReels) { reel in
                                    let rid = reel.int("id")
                                    return rid > 0 ? "\(rid)" : reel.string("video_url", fallback: reel.string("url"))
                                }) { row in
                                    let idx = row.index
                                    let reel = row.element
                                    let rid = reel.int("id") > 0 ? reel.int("id") : (idx + 1)
                                    let authorId = reel.int("user_id") > 0 ? reel.int("user_id") : (reel.object("user")?.int("id") ?? 0)
                                    let author = reel.string("user_name", fallback: reel.object("user")?.string("name", fallback: "Lipslay Specialist") ?? "Lipslay Specialist")
                                    let pageSelected = (currentPageId ?? (visibleReels.first?.int("id") ?? 1)) == rid
                                    DriverFullScreenReelPageView(
                                        reel: reel,
                                        isActive: isTabActive && scenePhase == .active && !isAnyOverlayOpen && !voipManager.hasActiveCall && pageSelected,
                                        isHdEnabled: isHdEnabled,
                                        isMuted: $isMuted,
                                        isLiked: likedIds.contains(rid) || reel.bool("is_liked"),
                                        isSaved: savedIds.contains(rid) || reel.bool("is_saved"),
                                        isFollowed: followedUserIds.contains(authorId) || reel.bool("is_following"),
                                        isOpeningChat: openingChatReelId == rid,
                                        isAnyChatOpening: openingChatReelId != nil,
                                        onLike: { toggleLike(reelId: rid) },
                                        onComment: { activeCommentReelId = rid },
                                        onGift: { activeGiftReel = reel },
                                        onSave: { toggleSave(reelId: rid) },
                                        onFollow: { toggleFollow(authorId: authorId, reelId: rid) },
                                        onChatExpert: {
                                            guard openingChatReelId == nil, authorId > 0, authorId != session.userId else { return }
                                            openingChatReelId = rid
                                            Task {
                                                let conv = await DriverChatResolution.resolveUserConversation(userId: authorId, fallbackTitle: author)
                                                await MainActor.run {
                                                    openingChatReelId = nil
                                                    activeChat = DriverQuickChatTarget(
                                                        conversationId: conv.conversationId,
                                                        uuid: conv.uuid,
                                                        title: conv.title,
                                                        peerPhone: conv.peerPhone,
                                                        peerUserId: authorId,
                                                        targetRole: "staff"
                                                    )
                                                }
                                            }
                                        },
                                        onReportReel: {
                                            reportReel(reelId: rid, authorId: authorId)
                                        },
                                        onBlockCreator: {
                                            blockCreator(authorId: authorId, authorName: author)
                                        }
                                    )
                                    .frame(width: geo.size.width, height: geo.size.height)
                                    .id(rid)
                                    .onAppear {
                                        if currentPageId == nil {
                                            currentPageId = rid
                                        }
                                        trackReelView(reelId: rid)
                                        preloadUpcomingReels(afterIndex: idx)
                                        if idx >= visibleReels.count - 3 {
                                            loadMoreReelsIfNeeded()
                                        }
                                    }
                                }
                            }
                            .scrollTargetLayout()
                        }
                        .scrollTargetBehavior(.paging)
                        .scrollPosition(id: $currentPageId)
                        .refreshable {
                            loadReels()
                        }
                    }
                    .ignoresSafeArea(edges: .top)
                }

                if let moderationBanner {
                    Text(moderationBanner)
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.78))
                        .clipShape(Capsule())
                        .padding(.top, 54)
                }

                // Floating Glassmorphic Top Bar (`Studio` + `For You | Following` + `✨ HD` + Mute + `+ Create`)
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Button {
                            studioInitialTab = 1
                            showStudioSheet = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "film.stack.fill")
                                Text("Studio")
                                    .lineLimit(1)
                            }
                            .font(.system(size: 11.5, weight: .bold))
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(Color.black.opacity(0.56))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(Color.white.opacity(0.28), lineWidth: 1))
                        }

                        Spacer(minLength: 4)

                        // For You | Following Switcher
                        HStack(spacing: 2) {
                            Button {
                                if selectedFeedTab != "for_you" {
                                    selectedFeedTab = "for_you"
                                    loadReels()
                                }
                            } label: {
                                Text("For You")
                                    .font(.system(size: 11.5, weight: selectedFeedTab == "for_you" ? .heavy : .semibold))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .foregroundStyle(selectedFeedTab == "for_you" ? .white : .white.opacity(0.65))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 6)
                                    .background(selectedFeedTab == "for_you" ? Color.white.opacity(0.20) : Color.clear)
                                    .clipShape(Capsule())
                            }
                            Button {
                                if selectedFeedTab != "following" {
                                    selectedFeedTab = "following"
                                    loadReels()
                                }
                            } label: {
                                Text("Following")
                                    .font(.system(size: 11.5, weight: selectedFeedTab == "following" ? .heavy : .semibold))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .foregroundStyle(selectedFeedTab == "following" ? .white : .white.opacity(0.65))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 6)
                                    .background(selectedFeedTab == "following" ? Color.white.opacity(0.20) : Color.clear)
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(2)
                        .background(Color.black.opacity(0.52))
                        .clipShape(Capsule())
                        .fixedSize(horizontal: true, vertical: false)

                        Spacer(minLength: 4)

                        Button {
                            isHdEnabled.toggle()
                        } label: {
                            Text("✨ HD")
                                .font(.system(size: 10.5, weight: .heavy))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundStyle(isHdEnabled ? DriverPalette.inkDark : .white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(isHdEnabled ? DriverPalette.gold : Color.black.opacity(0.52))
                                .clipShape(Capsule())
                        }

                        Button {
                            isMuted.toggle()
                        } label: {
                            Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                                .background(Color.black.opacity(0.52))
                                .clipShape(Circle())
                        }

                        Button {
                            studioInitialTab = 0
                            showStudioSheet = true
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 13, weight: .heavy))
                                .foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                                .background(DriverPalette.coralGradient)
                                .clipShape(Circle())
                        }
                    }

                    HStack(spacing: 8) {
                        Button {
                            showMusicSearchSheet = true
                        } label: {
                            Label("Sounds", systemImage: "music.note")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.black.opacity(0.52))
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 1))
                        }

                        Button {
                            showLiveBroadcastSheet = true
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(DriverPalette.danger)
                                    .frame(width: 6, height: 6)
                                Text("Go Live")
                            }
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.black.opacity(0.52))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(DriverPalette.danger.opacity(0.55), lineWidth: 1))
                        }

                        Spacer()
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showMusicSearchSheet) {
                DriverReelMusicSearchSheet { track in
                    selectedMusicTrack = track
                    showModerationNotice("Selected sound: \(track.title)")
                }
                .environment(\.colorScheme, .dark)
            }
            .sheet(isPresented: $showLiveBroadcastSheet) {
                DriverLiveBroadcastPreviewSheet()
                    .environment(\.colorScheme, .dark)
            }
            .sheet(isPresented: $showStudioSheet) {
                DriverCameraAndReelStudioSheet(
                    initialTab: studioInitialTab,
                    existingReels: reels,
                    initialTrack: selectedMusicTrack
                ) {
                    selectedMusicTrack = nil
                    loadReels()
                }
                .environmentObject(DriverSessionStore.shared)
                .environment(DriverAuthStore.shared)
                .environment(\.colorScheme, .dark)
            }
            .sheet(isPresented: Binding(
                get: { activeCommentReelId != nil },
                set: { if !$0 { activeCommentReelId = nil } }
            )) {
                if let rid = activeCommentReelId {
                    DriverReelCommentsSheet(reelId: rid) { blockedUid in
                        blockedUserIds.insert(blockedUid)
                    }
                    .environmentObject(DriverSessionStore.shared)
                    .environment(DriverAuthStore.shared)
                    .environment(\.colorScheme, .dark)
                }
            }
            .sheet(isPresented: Binding(
                get: { activeGiftReel != nil },
                set: { if !$0 { activeGiftReel = nil } }
            )) {
                if let targetReel = activeGiftReel {
                    DriverReelGiftSheet(reel: targetReel) { giftName in
                        activeGiftReel = nil
                        showModerationNotice("Sent \(giftName) appreciation reaction!")
                    }
                    .environmentObject(DriverSessionStore.shared)
                    .environment(DriverAuthStore.shared)
                    .environment(\.colorScheme, .dark)
                }
            }
            .sheet(item: $activeChat) { chat in
                NavigationStack {
                    DriverChatThreadView(
                        conversationId: chat.conversationId,
                        conversationUuid: chat.uuid,
                        peerTitle: chat.title,
                        peerPhone: chat.peerPhone,
                        peerUserId: chat.peerUserId,
                        orderId: chat.orderId,
                        shipmentId: chat.shipmentId,
                        targetRole: chat.targetRole,
                        showsCloseButton: true
                    )
                }
                .environmentObject(DriverSessionStore.shared)
                .environment(DriverAuthStore.shared)
            }
            .onAppear {
                blockedUserIds = Set(UserDefaults.standard.array(forKey: "driver_blocked_user_ids") as? [Int] ?? [])
                if reels.isEmpty { loadReels() }
            }
        }
        .environment(\.colorScheme, .dark)
    }

    private func reportReel(reelId: Int, authorId: Int) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if reelId > 0 {
            reportedReelIds.insert(reelId)
        }
        showModerationNotice("Reel reported to Lipslay Trust & Safety.")
        Task {
            if reelId > 0,
               (try? await DriverApiClient.shared.post("/discover/reels/\(reelId)/report", body: [
                   "reel_id": reelId,
                   "reported_user_id": authorId,
                   "reason": "Objectionable reel content"
               ])) != nil {
                return
            }
            _ = try? await DriverApiClient.shared.post("/user/report", body: [
                "target_type": "reel",
                "target_id": reelId,
                "reported_user_id": authorId,
                "reason": "Objectionable reel content"
            ])
        }
    }

    private func blockCreator(authorId: Int, authorName: String) {
        guard authorId > 0 else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        Task {
            do {
                do {
                    _ = try await DriverApiClient.shared.post("/reels/users/\(authorId)/block", body: [
                        "blocked_user_id": authorId
                    ])
                } catch {
                    _ = try await DriverApiClient.shared.post("/discover/users/\(authorId)/block", body: [
                        "blocked_user_id": authorId
                    ])
                }
                await MainActor.run {
                    blockedUserIds.insert(authorId)
                    UserDefaults.standard.set(Array(blockedUserIds), forKey: "driver_blocked_user_ids")
                    showModerationNotice("\(authorName) blocked. Content hidden immediately.")
                }
            } catch {
                await MainActor.run {
                    showModerationNotice(error.localizedDescription)
                }
            }
        }
    }

    private func showModerationNotice(_ text: String) {
        moderationBanner = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            if moderationBanner == text {
                moderationBanner = nil
            }
        }
    }

    private func preloadUpcomingReels(afterIndex idx: Int) {
        guard !reels.isEmpty else { return }
        let slice = reels.dropFirst(idx + 1).prefix(2)
        let urls: [URL] = slice.compactMap { item in
            let v = item.string("video_url", fallback: item.string("url"))
            guard DriverReelMediaHelper.isReelVideoMedia(v, mediaType: item.string("media_type")) else { return nil }
            return DriverMediaURL.resolve(v)
        }
        DriverVideoCacheManager.shared.preload(urls: urls)
    }

    private func trackReelView(reelId: Int) {
        guard reelId > 0 else { return }
        Task {
            _ = try? await DriverApiClient.shared.post("/reels/\(reelId)/view")
        }
    }

    private func loadReels() {
        isLoading = true
        errorMessage = nil
        currentFeedPage = 1
        canLoadMorePages = true
        let feedParam = selectedFeedTab == "following" ? "&tab=following&filter=following" : ""

        Task {
            do {
                let res: DriverJSON
                if let primary = try? await DriverApiClient.shared.get("/reels?page=1&per_page=40\(feedParam)") {
                    res = primary
                } else {
                    res = try await DriverApiClient.shared.get("/reels/feed?page=1&per_page=40\(feedParam)")
                }
                let list = res.array("reels").isEmpty ? res.array("data") : res.array("reels")
                await MainActor.run {
                    self.reels = list
                    self.canLoadMorePages = list.count >= 20
                    if let first = self.visibleReels.first {
                        self.currentPageId = first.int("id") > 0 ? first.int("id") : 1
                    }
                    self.isLoading = false
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                    self.isLoading = false
                }
            }
        }
    }

    private func loadMoreReelsIfNeeded() {
        guard !isLoading, !isLoadingMore, canLoadMorePages else { return }
        isLoadingMore = true
        let nextPage = currentFeedPage + 1
        let feedParam = selectedFeedTab == "following" ? "&tab=following&filter=following" : ""

        Task {
            if let res = try? await DriverApiClient.shared.get("/reels?page=\(nextPage)&per_page=40\(feedParam)") {
                let list = res.array("reels").isEmpty ? res.array("data") : res.array("reels")
                await MainActor.run {
                    let existingIds = Set(self.reels.map { $0.int("id") })
                    let uniqueNew = list.filter { !existingIds.contains($0.int("id")) }
                    self.reels.append(contentsOf: uniqueNew)
                    self.currentFeedPage = nextPage
                    self.canLoadMorePages = list.count >= 20
                    self.isLoadingMore = false
                }
            } else {
                await MainActor.run {
                    self.canLoadMorePages = false
                    self.isLoadingMore = false
                }
            }
        }
    }

    private func toggleLike(reelId: Int) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if likedIds.contains(reelId) {
            likedIds.remove(reelId)
        } else {
            likedIds.insert(reelId)
        }
        Task {
            _ = try? await DriverApiClient.shared.post("/reels/\(reelId)/like")
        }
    }

    private func toggleSave(reelId: Int) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if savedIds.contains(reelId) {
            savedIds.remove(reelId)
        } else {
            savedIds.insert(reelId)
        }
        UserDefaults.standard.set(Array(savedIds), forKey: "driver_saved_reel_ids")
        Task {
            _ = try? await DriverApiClient.shared.post("/reels/\(reelId)/save")
        }
    }

    private func toggleFollow(authorId: Int, reelId: Int) {
        guard authorId > 0 else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if followedUserIds.contains(authorId) {
            followedUserIds.remove(authorId)
        } else {
            followedUserIds.insert(authorId)
        }
        Task {
            _ = try? await DriverApiClient.shared.post("/v1/users/\(authorId)/follow")
        }
    }
}

// MARK: - Single Vertical Full-Screen Reel Page (`AVPlayer` + Action Rail)
private struct DriverFullScreenReelPageView: View {
    let reel: DriverJSON
    let isActive: Bool
    var isHdEnabled: Bool = true
    @Binding var isMuted: Bool
    let isLiked: Bool
    let isSaved: Bool
    let isFollowed: Bool
    var isOpeningChat: Bool = false
    var isAnyChatOpening: Bool = false
    let onLike: () -> Void
    let onComment: () -> Void
    let onGift: () -> Void
    let onSave: () -> Void
    let onFollow: () -> Void
    let onChatExpert: () -> Void
    let onReportReel: () -> Void
    let onBlockCreator: () -> Void

    @State private var player: AVPlayer?
    @State private var isPausedByTap: Bool = false
    @State private var loopObserver: NSObjectProtocol?

    private var reelId: Int { reel.int("id") }
    private var authorId: Int {
        reel.int("user_id") > 0 ? reel.int("user_id") : (reel.object("user")?.int("id") ?? 0)
    }
    private var authorName: String {
        reel.string("user_name", fallback: reel.object("user")?.string("name", fallback: "Lipslay Specialist") ?? "Lipslay Specialist")
    }
    private var authorAvatar: String {
        reel.string("user_avatar", fallback: reel.object("user")?.string("avatar") ?? "")
    }
    private var caption: String {
        reel.string("caption", fallback: reel.string("title", fallback: "Lipslay UAE Studio Reel"))
    }
    private var thumbnailUrl: String {
        let raw = reel.string("thumbnail_url", fallback: reel.string("cover_url", fallback: reel.string("image")))
        return DriverReelMediaHelper.upgradeReelImageUrlToMaxQuality(raw)
    }
    private var rawVideoUrl: String {
        reel.string("video_url", fallback: reel.string("url"))
    }
    private var isVideo: Bool {
        DriverReelMediaHelper.isReelVideoMedia(rawVideoUrl, mediaType: reel.string("media_type"))
    }
    private var likesCount: Int {
        reel.int("likes_count", fallback: reel.int("likes")) + (isLiked && !reel.bool("is_liked") ? 1 : 0)
    }
    private var commentsCount: Int {
        reel.int("comments_count", fallback: reel.int("comments"))
    }
    private var shareURL: URL {
        URL(string: "\(DriverConfig.webOrigin)/reels?reel=\(max(1, reelId))") ?? URL(string: DriverConfig.webOrigin)!
    }

    var body: some View {
        ZStack {
            Color.black

            // Background Media: Cached AVPlayer for Video OR Full-Bleed Image
            if isVideo, let player {
                DriverCachedReelVideoLayer(player: player)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        isPausedByTap.toggle()
                        if isPausedByTap {
                            player.pause()
                        } else {
                            player.play()
                        }
                    }
            } else if let imgUrl = DriverMediaURL.resolve(thumbnailUrl) {
                ZStack {
                    AsyncImage(url: imgUrl) { phase in
                        if case .success(let image) = phase {
                            image.resizable().scaledToFill().blur(radius: 28).opacity(0.65)
                        }
                    }
                    AsyncImage(url: imgUrl) { phase in
                        if case .success(let image) = phase {
                            image.resizable().scaledToFit()
                        } else {
                            ProgressView().tint(.white)
                        }
                    }
                }
            } else {
                LinearGradient(
                    colors: [DriverPalette.inkDark, DriverPalette.brandNavy, DriverPalette.navBlue],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }

            if isPausedByTap && isVideo {
                Image(systemName: "play.fill")
                    .font(.system(size: 54))
                    .foregroundStyle(.white.opacity(0.85))
                    .shadow(radius: 10)
                    .allowsHitTesting(false)
            }

            // Bottom Legibility Scrim
            VStack {
                Spacer()
                LinearGradient(
                    colors: [.clear, .black.opacity(0.82)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 240)
            }
            .allowsHitTesting(false)

            // Foreground Author Info + Right Action Rail
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Spacer()

                    HStack(spacing: 8) {
                        DriverAvatarView(url: authorAvatar, name: authorName, size: 38)
                            .overlay(Circle().stroke(Color.white.opacity(0.6), lineWidth: 1.5))

                        Text(authorName)
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .lineLimit(1)

                        if authorId > 0 && authorId != DriverSessionStore.shared.userId {
                            Button(action: onFollow) {
                                Text(isFollowed ? "Following" : "Follow")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(isFollowed ? Color.white.opacity(0.22) : DriverPalette.coral)
                                    .clipShape(Capsule())
                            }
                        }
                    }

                    Text(caption)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(3)

                    if authorId > 0 && authorId != DriverSessionStore.shared.userId {
                        Button(action: onChatExpert) {
                            HStack(spacing: 6) {
                                if isOpeningChat {
                                    ProgressView()
                                        .scaleEffect(0.75)
                                        .tint(.white)
                                } else {
                                    Image(systemName: "bubble.left.and.bubble.right.fill")
                                }
                                Text("Message on Lipslay")
                            }
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color.white.opacity(0.18))
                            .clipShape(Capsule())
                        }
                        .disabled(isAnyChatOpening)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Right Vertical Action Rail (Like, Comment, Save, Share, Report/Block)
                VStack(spacing: 18) {
                    Button(action: onLike) {
                        VStack(spacing: 3) {
                            Image(systemName: isLiked ? "heart.fill" : "heart")
                                .font(.system(size: 26, weight: .semibold))
                                .foregroundStyle(isLiked ? DriverPalette.coral : .white)
                            Text("\(likesCount)")
                                .font(.caption2.bold())
                                .foregroundStyle(.white)
                        }
                    }

                    Button(action: onComment) {
                        VStack(spacing: 3) {
                            Image(systemName: "bubble.right.fill")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(.white)
                            Text("\(commentsCount)")
                                .font(.caption2.bold())
                                .foregroundStyle(.white)
                        }
                    }

                    Button(action: onGift) {
                        VStack(spacing: 3) {
                            Image(systemName: "hands.clap.fill")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(DriverPalette.gold)
                            Text("Cheer")
                                .font(.caption2.bold())
                                .foregroundStyle(.white)
                        }
                    }

                    Button(action: onSave) {
                        VStack(spacing: 3) {
                            Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(isSaved ? DriverPalette.gold : .white)
                            Text("Save")
                                .font(.caption2.bold())
                                .foregroundStyle(.white)
                        }
                    }

                    ShareLink(item: shareURL) {
                        VStack(spacing: 3) {
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 23, weight: .semibold))
                                .foregroundStyle(.white)
                            Text("Share")
                                .font(.caption2.bold())
                                .foregroundStyle(.white)
                        }
                    }

                    Menu {
                        Button(role: .destructive, action: onReportReel) {
                            Label("Report Reel", systemImage: "exclamationmark.bubble.fill")
                        }
                        if authorId > 0 && authorId != DriverSessionStore.shared.userId {
                            Button(role: .destructive, action: onBlockCreator) {
                                Label("Block Creator", systemImage: "hand.raised.fill")
                            }
                        }
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: "ellipsis.circle.fill")
                                .font(.system(size: 23, weight: .semibold))
                                .foregroundStyle(.white)
                            Text("More")
                                .font(.caption2.bold())
                                .foregroundStyle(.white)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 26)
        }
        .onAppear {
            setupPlayerIfNeeded()
            syncPlayback(active: isActive)
        }
        .onChange(of: isActive) { _, active in
            syncPlayback(active: active)
        }
        .onChange(of: isPausedByTap) { _, _ in
            syncPlayback(active: isActive)
        }
        .onChange(of: isMuted) { _, muted in
            player?.isMuted = muted
        }
        .onDisappear {
            player?.pause()
            if let obs = loopObserver {
                NotificationCenter.default.removeObserver(obs)
                loopObserver = nil
            }
        }
    }

    private func setupPlayerIfNeeded() {
        guard isVideo, player == nil, let remoteURL = DriverMediaURL.resolve(rawVideoUrl) else { return }
        let playURL = DriverVideoCacheManager.shared.cachedOrRemoteURL(for: remoteURL)
        let item = AVPlayerItem(url: playURL)
        let avPlayer = AVPlayer(playerItem: item)
        avPlayer.isMuted = isMuted
        avPlayer.automaticallyWaitsToMinimizeStalling = true
        self.player = avPlayer
    }

    private func syncPlayback(active: Bool) {
        guard let player else { return }
        player.isMuted = isMuted
        if active && !isPausedByTap {
            if loopObserver == nil, let item = player.currentItem {
                loopObserver = NotificationCenter.default.addObserver(
                    forName: .AVPlayerItemDidPlayToEndTime,
                    object: item,
                    queue: .main
                ) { _ in
                    player.seek(to: .zero)
                    player.play()
                }
            }
            player.play()
        } else {
            if let obs = loopObserver {
                NotificationCenter.default.removeObserver(obs)
                loopObserver = nil
            }
            player.pause()
        }
    }
}

// MARK: - Reel Studio Sheet: Create (`0.5x–3x` Camera + Multipart Upload) & Manage/Delete Own Reels
struct DriverCameraAndReelStudioSheet: View {
    @Environment(\.dismiss) private var dismiss
    var initialTab: Int = 0
    var existingReels: [DriverJSON] = []
    var initialTrack: DriverSelectedMusicTrack? = nil
    var onPublished: () -> Void

    @State private var selectedTab: Int = 0
    @State private var caption = ""
    @State private var selectedLens = "✨ Clean"
    @State private var selectedClipDuration = "30s Reel"
    @State private var selectedHookStart = "0s Intro"
    @State private var selectedTrack: DriverSelectedMusicTrack? = nil
    @State private var showMusicPicker = false
    @State private var showCameraStudio = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var capturedMedia: DriverCapturedMedia?
    @State private var isPublishing = false
    @State private var uploadError: String?

    @State private var myReels: [DriverJSON] = []
    @State private var isLoadingMyReels = false
    @State private var myReelsError: String? = nil

    private let arLenses = ["✨ Clean", "👑 Bridal Crown", "💎 Kirakira Stars", "🌸 Rose Hearts", "🕶️ Dubai VIP Gold", "🌓 Before / After"]
    private let clipDurations = ["15s Clip", "30s Reel", "1 Min (60s)"]
    private let hookStarts = ["0s Intro", "30s Chorus", "60s Beat Drop"]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Studio Mode", selection: $selectedTab) {
                    Text("Create Reel").tag(0)
                    Text("Manage Studio").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if selectedTab == 0 {
                    createReelForm
                } else {
                    manageMyReelsView
                }
            }
            .navigationTitle("🎬 Reel Studio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .fullScreenCover(isPresented: $showCameraStudio) {
                DriverCameraStudioSheet(title: "Reel Camera (0.5x–3x)", mode: .photoAndVideo) { media in
                    self.capturedMedia = media
                }
            }
            .sheet(isPresented: $showMusicPicker) {
                DriverReelMusicSearchSheet { track in
                    self.selectedTrack = track
                }
            }
            .onAppear {
                selectedTab = initialTab
                if selectedTrack == nil {
                    selectedTrack = initialTrack
                }
                Task { await loadMyReels() }
            }
        }
    }

    private var createReelForm: some View {
        Form {
            Section("Video / Photo Capture (0.5x – 3x Zoom)") {
                Button {
                    showCameraStudio = true
                } label: {
                    Label("Open 0.5x–3x Camera Studio", systemImage: "camera.aperture")
                        .font(.subheadline.bold())
                        .foregroundStyle(DriverPalette.coral)
                }

                PhotosPicker(selection: $pickerItem, matching: .any(of: [.videos, .images])) {
                    Label("Choose Video or Photo from Library", systemImage: "photo.on.rectangle.angled")
                        .font(.subheadline)
                }
                .onChange(of: pickerItem) { _, newItem in
                    guard let newItem else { return }
                    Task {
                        let isVid = newItem.supportedContentTypes.contains { $0.conforms(to: .movie) || $0.conforms(to: .video) }
                        if let data = try? await newItem.loadTransferable(type: Data.self) {
                            if isVid {
                                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("reel_\(Int(Date().timeIntervalSince1970)).mp4")
                                try? data.write(to: tmp)
                                await MainActor.run { self.capturedMedia = .video(tmp, data) }
                            } else {
                                await MainActor.run { self.capturedMedia = .photo(data) }
                            }
                        }
                        pickerItem = nil
                    }
                }

                if let capturedMedia {
                    switch capturedMedia {
                    case .photo(let data):
                        if let ui = UIImage(data: data) {
                            Image(uiImage: ui)
                                .resizable()
                                .scaledToFill()
                                .frame(height: 180)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    case .video(let url, let data):
                        HStack {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundStyle(DriverPalette.emerald)
                            Text("Video attached (\(url.lastPathComponent), \(max(1, data.count / 1024)) KB)")
                                .font(.caption.bold())
                        }
                    }
                }
            }

            Section("Caption & Lens") {
                TextField("Describe your Lipslay fleet / salon reel...", text: $caption, axis: .vertical)
                    .lineLimit(2...4)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(arLenses, id: \.self) { lens in
                            let active = selectedLens == lens
                            Button {
                                selectedLens = lens
                            } label: {
                                Text(lens)
                                    .font(.caption.bold())
                                    .foregroundStyle(active ? .white : .primary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(active ? DriverPalette.coral : Color(.secondarySystemFill))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            Section("Sound & Music") {
                if let track = selectedTrack {
                    HStack(spacing: 10) {
                        Image(systemName: "music.note")
                            .foregroundStyle(DriverPalette.coral)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            if !track.artist.isEmpty {
                                Text(track.artist)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        Button("Change") {
                            showMusicPicker = true
                        }
                        .font(.caption.bold())
                        .buttonStyle(.borderless)

                        Button(role: .destructive) {
                            selectedTrack = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    Button {
                        showMusicPicker = true
                    } label: {
                        Label("Add Sound / Music", systemImage: "music.note.list")
                            .font(.subheadline.weight(.semibold))
                    }
                }
            }

            Section("Clip Trim") {
                Picker("Duration", selection: $selectedClipDuration) {
                    ForEach(clipDurations, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.segmented)

                Picker("Hook Offset", selection: $selectedHookStart) {
                    ForEach(hookStarts, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.segmented)
            }

            if let uploadError {
                Section {
                    Text(uploadError)
                        .font(.caption.bold())
                        .foregroundStyle(DriverPalette.danger)
                }
            }

            Section {
                DriverPrimaryButton(
                    title: isPublishing ? "Uploading Reel..." : "🚀 Publish Reel",
                    icon: "icloud.and.arrow.up.fill",
                    isLoading: isPublishing,
                    disabled: caption.trimmingCharacters(in: .whitespaces).isEmpty && capturedMedia == nil
                ) {
                    submitReel(action: "publish")
                }

                Button {
                    submitReel(action: "draft")
                } label: {
                    Text("📝 Save Draft")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .disabled(isPublishing)
            }
        }
    }

    private var manageMyReelsView: some View {
        Group {
            if isLoadingMyReels && myReels.isEmpty {
                Spacer()
                ProgressView("Loading your reels…")
                Spacer()
            } else if let myReelsError, myReels.isEmpty {
                Spacer()
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(DriverPalette.danger)
                    Text("Could Not Load Studio Reels")
                        .font(.headline)
                    Text(myReelsError)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                    Button("Retry") {
                        Task { await loadMyReels() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(DriverPalette.coral)
                }
                Spacer()
            } else if myReels.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "film.stack")
                        .font(.system(size: 42))
                        .foregroundStyle(.secondary)
                    Text("No Studio Reels Yet")
                        .font(.headline)
                    Text("Switch to Create Reel above to record with 0.5x–3x optical zoom.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                }
                Spacer()
            } else {
                VStack(spacing: 0) {
                    if let myReelsError {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(DriverPalette.danger)
                            Text(myReelsError)
                                .font(.caption2)
                                .foregroundStyle(DriverPalette.danger)
                            Spacer()
                            Button("Retry") {
                                Task { await loadMyReels() }
                            }
                            .font(.caption2.bold())
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                    }
                    List {
                        ForEach(driverStableRows(myReels) { r in
                            let rid = r.int("id")
                            return rid > 0 ? "\(rid)" : r.string("video_url", fallback: r.string("caption"))
                        }) { row in
                            let idx = row.index
                            let r = row.element
                            let rid = r.int("id")
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(r.string("caption", fallback: r.string("title", fallback: "Reel #\(rid)")))
                                        .font(.subheadline.bold())
                                        .lineLimit(1)
                                    Text("\(r.string("status", fallback: "published").capitalized) · \(r.int("views_count", fallback: r.int("views"))) views · \(r.int("likes_count", fallback: r.int("likes"))) likes")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    deleteReel(at: idx, reelId: rid)
                                } label: {
                                    Image(systemName: "trash.fill")
                                        .foregroundStyle(DriverPalette.danger)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
        }
    }

    private func loadMyReels() async {
        await MainActor.run {
            self.isLoadingMyReels = true
            self.myReelsError = nil
        }
        let myUid = DriverSessionStore.shared.userId
        guard myUid > 0 else {
            await MainActor.run {
                self.myReels = []
                self.myReelsError = "Sign in to load your creator reels."
                self.isLoadingMyReels = false
            }
            return
        }

        func extractCreatorReels(from res: DriverJSON) -> [DriverJSON] {
            let direct = res.array("reels")
            if !direct.isEmpty { return direct }
            if let creatorReels = res.object("creator")?.array("reels"), !creatorReels.isEmpty {
                return creatorReels
            }
            if let dataObj = res.object("data") {
                let nested = dataObj.array("reels")
                if !nested.isEmpty { return nested }
                let nestedItems = dataObj.array("items")
                if !nestedItems.isEmpty { return nestedItems }
            }
            return res.array("data")
        }

        do {
            let res = try await DriverApiClient.shared.get("/reels/creator/\(myUid)/profile")
            let arr = extractCreatorReels(from: res)
            await MainActor.run {
                self.myReels = arr
                self.isLoadingMyReels = false
            }
            return
        } catch {
            do {
                let fb = try await DriverApiClient.shared.get("/reels/v2/feed?author_id=\(myUid)")
                let arr = extractCreatorReels(from: fb)
                await MainActor.run {
                    self.myReels = arr
                    self.isLoadingMyReels = false
                }
                return
            } catch let fbError {
                let filtered = existingReels.filter { r in
                    let uid = r.int("user_id") > 0 ? r.int("user_id") : (r.object("user")?.int("id") ?? 0)
                    return uid == myUid
                }
                await MainActor.run {
                    self.myReels = filtered
                    self.myReelsError = fbError.localizedDescription
                    self.isLoadingMyReels = false
                }
            }
        }
    }

    private func deleteReel(at index: Int, reelId: Int) {
        if reelId > 0 {
            myReels.removeAll { $0.int("id") == reelId }
        } else if myReels.indices.contains(index) {
            myReels.remove(at: index)
        }
        guard reelId > 0 else { return }
        Task {
            if (try? await DriverApiClient.shared.delete("/reels/\(reelId)")) == nil {
                _ = try? await DriverApiClient.shared.post("/reels/\(reelId)/delete")
            }
            await MainActor.run {
                onPublished()
            }
        }
    }

    private func submitReel(action: String) {
        isPublishing = true
        uploadError = nil
        let cleanCaption = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedCaption = cleanCaption.isEmpty ? "Lipslay Fleet Studio Reel" : cleanCaption

        let chosenTrack = selectedTrack
        Task {
            var fields: [String: String] = [
                "caption": resolvedCaption,
                "title": resolvedCaption,
                "lens": selectedLens,
                "clip_duration": selectedClipDuration,
                "hook_start": selectedHookStart,
                "action": action,
                "status": action == "draft" ? "draft" : "published"
            ]
            if let chosenTrack {
                if !chosenTrack.id.isEmpty {
                    fields["music_id"] = chosenTrack.id
                    fields["sound_id"] = chosenTrack.id
                }
                if !chosenTrack.title.isEmpty {
                    fields["audio_title"] = chosenTrack.title
                    fields["sound_title"] = chosenTrack.title
                }
                if !chosenTrack.artist.isEmpty {
                    fields["audio_artist"] = chosenTrack.artist
                }
                if !chosenTrack.audioUrl.isEmpty {
                    fields["audio_url"] = chosenTrack.audioUrl
                }
            }

            do {
                if let media = capturedMedia {
                    switch media {
                    case .video(_, let data):
                        let primaryRes = try? await DriverAPIClient.shared.uploadMultipart(
                            "reels",
                            fields: fields,
                            fileField: "video",
                            fileName: "reel_\(Int(Date().timeIntervalSince1970)).mp4",
                            mimeType: "video/mp4",
                            fileData: data
                        )
                        let primaryOk = primaryRes != nil
                            && !(primaryRes?.isEmpty ?? true)
                            && primaryRes?["errors"] == nil
                            && primaryRes?["error"] == nil
                            && (primaryRes?["status"] as? Bool != false)
                        if !primaryOk {
                            let fbRes = try await DriverAPIClient.shared.uploadMultipart(
                                "reels",
                                fields: fields,
                                fileField: "media",
                                fileName: "reel_\(Int(Date().timeIntervalSince1970)).mp4",
                                mimeType: "video/mp4",
                                fileData: data
                            )
                            if fbRes["errors"] != nil || fbRes["error"] != nil || (fbRes["status"] as? Bool == false) {
                                throw DriverApiError.message(fbRes.string("message", fallback: fbRes.string("error", fallback: "Unable to upload reel video.")), 422)
                            }
                        }
                    case .photo(let data):
                        let res = try await DriverAPIClient.shared.uploadMultipart(
                            "reels",
                            fields: fields,
                            fileField: "media",
                            fileName: "reel_\(Int(Date().timeIntervalSince1970)).jpg",
                            mimeType: "image/jpeg",
                            fileData: data
                        )
                        if res["errors"] != nil || res["error"] != nil || (res["status"] as? Bool == false) {
                            throw DriverApiError.message(res.string("message", fallback: res.string("error", fallback: "Unable to upload reel photo.")), 422)
                        }
                    }
                } else {
                    let res = try await DriverApiClient.shared.post("/reels", body: fields)
                    if res.raw["errors"] != nil || res.raw["error"] != nil || (res.raw["status"] as? Bool == false) {
                        throw DriverApiError.message(res.string("message", fallback: res.string("error", fallback: "Unable to publish reel.")), 422)
                    }
                }

                await MainActor.run {
                    self.isPublishing = false
                    onPublished()
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    self.isPublishing = false
                    self.uploadError = error.localizedDescription
                }
            }
        }
    }
}

struct DriverReelCommentsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let reelId: Int
    var onBlockedUser: ((Int) -> Void)? = nil
    @State private var comments: [DriverJSON] = []
    @State private var blockedUserIds: Set<Int> = Set(UserDefaults.standard.array(forKey: "driver_blocked_user_ids") as? [Int] ?? [])
    @State private var reportedCommentIds: Set<Int> = []
    @State private var moderationNotice: String?
    @State private var draft = ""
    @State private var isLoading = true

    private var visibleComments: [DriverJSON] {
        comments.filter { c in
            let cid = c.int("id")
            let uid = c.int("user_id") > 0 ? c.int("user_id") : (c.object("user")?.int("id") ?? 0)
            if cid > 0 && reportedCommentIds.contains(cid) { return false }
            if uid > 0 && blockedUserIds.contains(uid) { return false }
            let body = c.string("comment", fallback: c.string("body"))
            if !DriverReelAdultFilter.isCleanText(body) { return false }
            return true
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let moderationNotice {
                    Text(moderationNotice)
                        .font(.caption.bold())
                        .foregroundStyle(DriverPalette.emerald)
                        .padding(.vertical, 6)
                }

                if isLoading {
                    Spacer()
                    ProgressView()
                    Spacer()
                } else if visibleComments.isEmpty {
                    Spacer()
                    Text("No comments yet. Say hello!")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                } else {
                    List {
                        ForEach(driverStableRows(visibleComments) { c in
                            let cid = c.int("id")
                            return cid > 0 ? "\(cid)" : "\(c.string("created_at"))_\(c.string("body", fallback: c.string("comment")))"
                        }) { row in
                            let c = row.element
                            let cid = c.int("id")
                            let uid = c.int("user_id") > 0 ? c.int("user_id") : (c.object("user")?.int("id") ?? 0)
                            let uname = c.string("user_name", fallback: c.object("user")?.string("name", fallback: "Member") ?? "Member")
                            HStack(alignment: .top, spacing: 8) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(uname)
                                        .font(.caption.bold())
                                    Text(c.string("comment", fallback: c.string("body")))
                                        .font(.subheadline)
                                }
                                Spacer()
                                Menu {
                                    Button(role: .destructive) {
                                        reportComment(commentId: cid, authorId: uid)
                                    } label: {
                                        Label("Report Comment", systemImage: "exclamationmark.bubble.fill")
                                    }
                                    if uid > 0 && uid != DriverSessionStore.shared.userId {
                                        Button(role: .destructive) {
                                            blockCommentAuthor(authorId: uid, authorName: uname)
                                        } label: {
                                            Label("Block User", systemImage: "hand.raised.fill")
                                        }
                                    }
                                } label: {
                                    Image(systemName: "ellipsis")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .padding(6)
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }

                HStack(spacing: 8) {
                    TextField("Add a comment...", text: $draft)
                        .textFieldStyle(.roundedBorder)
                    Button("Post") {
                        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !text.isEmpty else { return }
                        guard DriverReelAdultFilter.isCleanText(text) else {
                            moderationNotice = "Explicit or adult language is not permitted on Lipslay Reels."
                            return
                        }
                        draft = ""
                        Task {
                            _ = try? await DriverApiClient.shared.post(
                                "/reels/\(reelId)/comments",
                                body: ["body": text, "comment": text]
                            )
                            await loadComments()
                        }
                    }
                    .font(.caption.bold())
                }
                .padding(12)
            }
            .navigationTitle("Comments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button(role: .destructive) {
                            moderationNotice = "Reel reported to Lipslay Trust & Safety."
                            Task {
                                if reelId > 0,
                                   (try? await DriverApiClient.shared.post("/discover/reels/\(reelId)/report", body: [
                                       "reel_id": reelId,
                                       "reason": "Objectionable reel content"
                                   ])) != nil {
                                    return
                                }
                                _ = try? await DriverApiClient.shared.post("/user/report", body: [
                                    "target_type": "reel",
                                    "target_id": reelId,
                                    "reason": "Objectionable reel content"
                                ])
                            }
                        } label: {
                            Label("Report Reel", systemImage: "exclamationmark.bubble.fill")
                        }
                    } label: {
                        Image(systemName: "flag")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                await loadComments()
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func reportComment(commentId: Int, authorId: Int) {
        if commentId > 0 {
            reportedCommentIds.insert(commentId)
        }
        moderationNotice = "Comment reported to Trust & Safety."
        Task {
            _ = try? await DriverApiClient.shared.post("/user/report", body: [
                "target_type": "reel_comment",
                "target_id": commentId > 0 ? commentId : reelId,
                "reported_user_id": authorId,
                "reason": "Objectionable comment"
            ])
        }
    }

    private func blockCommentAuthor(authorId: Int, authorName: String) {
        guard authorId > 0 else { return }
        Task {
            do {
                do {
                    _ = try await DriverApiClient.shared.post("/reels/users/\(authorId)/block", body: [
                        "blocked_user_id": authorId
                    ])
                } catch {
                    _ = try await DriverApiClient.shared.post("/discover/users/\(authorId)/block", body: [
                        "blocked_user_id": authorId
                    ])
                }
                await MainActor.run {
                    blockedUserIds.insert(authorId)
                    UserDefaults.standard.set(Array(blockedUserIds), forKey: "driver_blocked_user_ids")
                    onBlockedUser?(authorId)
                    moderationNotice = "\(authorName) blocked."
                }
            } catch {
                await MainActor.run {
                    moderationNotice = error.localizedDescription
                }
            }
        }
    }

    private func loadComments() async {
        isLoading = true
        if let res = try? await DriverApiClient.shared.get("/reels/\(reelId)/comments") {
            comments = res.array("comments").isEmpty ? res.array("data") : res.array("comments")
        }
        isLoading = false
    }
}

// MARK: - Complimentary Appreciation Reactions Sheet (`POST /reels/{id}/gift`)
struct DriverReelGiftSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var session: DriverSessionStore
    let reel: DriverJSON
    let onGiftSent: (String) -> Void

    @State private var selectedGiftId: String = "rose"
    @State private var isSending: Bool = false
    @State private var errorMessage: String?

    private let reactions: [(id: String, emoji: String, name: String)] = [
        ("rose", "🌹", "Luxury Rose"),
        ("sparkle", "✨", "Golden Sparkle"),
        ("perfume", "💎", "Oud Appreciation"),
        ("crown", "👑", "Royal Crown")
    ]

    private var chosenReaction: (id: String, emoji: String, name: String) {
        reactions.first { $0.id == selectedGiftId } ?? reactions[0]
    }

    var body: some View {
        let reelId = reel.int("id")
        let creatorName = reel.string("user_name", fallback: reel.object("user")?.string("name", fallback: "Creator") ?? "Creator")

        NavigationStack {
            VStack(spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Send Appreciation to \(creatorName)")
                            .font(.subheadline.bold())
                        Text("Complimentary fleet & specialist reaction")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(DriverPalette.emerald)
                    }
                    Spacer()
                    Text("FREE")
                        .font(.caption2.weight(.heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(DriverPalette.emerald)
                        .clipShape(Capsule())
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(reactions, id: \.id) { reaction in
                        let selected = selectedGiftId == reaction.id
                        Button {
                            selectedGiftId = reaction.id
                        } label: {
                            VStack(spacing: 6) {
                                Text(reaction.emoji)
                                    .font(.system(size: 32))
                                Text(reaction.name)
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
                                Text("Complimentary")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(DriverPalette.emerald)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(selected ? DriverPalette.coral.opacity(0.26) : Color.white.opacity(0.08))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14)
                                    .stroke(selected ? DriverPalette.gold : Color.white.opacity(0.14), lineWidth: 1.5)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                    }
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption.bold())
                        .foregroundStyle(DriverPalette.danger)
                }

                DriverPrimaryButton(
                    title: isSending ? "Sending Reaction..." : "Send \(chosenReaction.emoji) \(chosenReaction.name)",
                    icon: "hands.clap.fill",
                    isLoading: isSending
                ) {
                    sendComplimentaryReaction(reelId: reelId)
                }

                Spacer(minLength: 0)
            }
            .padding(18)
            .navigationTitle("Appreciation Reactions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func sendComplimentaryReaction(reelId: Int) {
        let reaction = chosenReaction
        isSending = true
        errorMessage = nil

        Task {
            do {
                _ = try await DriverApiClient.shared.post("/reels/\(reelId)/gift", body: [
                    "gift_type": reaction.id,
                    "gift_id": reaction.id,
                    "amount": 0,
                    "is_complimentary": true
                ])
                await MainActor.run {
                    isSending = false
                    onGiftSent("\(reaction.emoji) \(reaction.name)")
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    isSending = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}

// MARK: - Sound / Music Search Sheet (`GET /reels/music`)
struct DriverReelMusicSearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onSelectTrack: (DriverSelectedMusicTrack) -> Void

    @State private var searchQuery: String = ""
    @State private var tracks: [DriverJSON] = []
    @State private var isLoading: Bool = true
    @State private var previewPlayer: AVPlayer?
    @State private var playingTrackId: String? = nil

    private var filteredTracks: [DriverJSON] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return tracks }
        return tracks.filter { track in
            track.string("title", fallback: track.string("name")).localizedCaseInsensitiveContains(q) ||
            track.string("artist", fallback: track.string("author")).localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search sounds, beats, or artists...", text: $searchQuery)
                        .autocorrectionDisabled()
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                            Task { await loadTracks() }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 16)
                .onSubmit {
                    Task { await loadTracks() }
                }

                if isLoading && tracks.isEmpty {
                    Spacer()
                    ProgressView("Loading Sounds…")
                    Spacer()
                } else if filteredTracks.isEmpty {
                    Spacer()
                    VStack(spacing: 10) {
                        Image(systemName: "music.note.list")
                            .font(.system(size: 38))
                            .foregroundStyle(.secondary)
                        Text("No matching sounds found")
                            .font(.subheadline.bold())
                        Text("Try a different search term or pull to refresh.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                } else {
                    List {
                        ForEach(driverStableRows(filteredTracks) { track in
                            let tid = track.string("id")
                            return !tid.isEmpty ? tid : track.string("audio_url", fallback: track.string("title", fallback: track.string("name")))
                        }) { row in
                            let idx = row.index
                            let track = row.element
                            let tid = track.string("id", fallback: "\(idx + 1)")
                            let title = track.string("title", fallback: track.string("name", fallback: "Track \(idx + 1)"))
                            let artist = track.string("artist", fallback: track.string("author", fallback: "Lipslay Audio"))
                            let duration = track.string("duration_formatted", fallback: track.string("duration_label", fallback: track.string("duration", fallback: "0:36")))
                            let audioUrl = track.string("audio_url", fallback: track.string("url"))

                            HStack(spacing: 12) {
                                Button {
                                    togglePreview(trackId: tid, urlStr: audioUrl)
                                } label: {
                                    Image(systemName: playingTrackId == tid ? "pause.circle.fill" : "play.circle.fill")
                                        .font(.title2)
                                        .foregroundStyle(DriverPalette.coral)
                                }
                                .buttonStyle(.plain)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(title)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                    Text("\(artist) • \(duration)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }

                                Spacer()

                                Button("Use") {
                                    stopPreview()
                                    onSelectTrack(DriverSelectedMusicTrack(
                                        id: track.string("id"),
                                        title: title,
                                        artist: artist,
                                        audioUrl: audioUrl
                                    ))
                                    dismiss()
                                }
                                .font(.caption.bold())
                                .buttonStyle(.borderedProminent)
                                .tint(DriverPalette.navBlue)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    .listStyle(.plain)
                    .refreshable {
                        await loadTracks()
                    }
                }
            }
            .padding(.top, 10)
            .navigationTitle("Sounds & Music")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        stopPreview()
                        dismiss()
                    }
                }
            }
            .task {
                await loadTracks()
            }
            .onDisappear {
                stopPreview()
            }
        }
    }

    private func loadTracks() async {
        isLoading = true
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let encoded = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let path = encoded.isEmpty ? "/reels/music" : "/reels/music?q=\(encoded)"
        if let res = try? await DriverApiClient.shared.get(path) {
            let list = res.array("tracks").isEmpty
                ? (res.array("music").isEmpty ? res.array("data") : res.array("music"))
                : res.array("tracks")
            tracks = list
        }
        isLoading = false
    }

    private func togglePreview(trackId: String, urlStr: String) {
        if playingTrackId == trackId {
            stopPreview()
            return
        }
        stopPreview()
        guard let url = DriverMediaURL.resolve(urlStr) else { return }
        let player = AVPlayer(url: url)
        previewPlayer = player
        playingTrackId = trackId
        player.play()
    }

    private func stopPreview() {
        previewPlayer?.pause()
        previewPlayer = nil
        playingTrackId = nil
    }
}

// MARK: - Live Camera Broadcast Preview Sheet (`AVCaptureSession` + Multi-Guest / PK + Live Comments)
private final class DriverLiveCameraHardwareBox: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.lipslay.driver.livebroadcast.camera", qos: .userInitiated)

    func start(front: Bool, completion: @escaping @Sendable (Bool) -> Void) {
        #if targetEnvironment(simulator)
        completion(false)
        #else
        queue.async { [self] in
            let status = AVCaptureDevice.authorizationStatus(for: .video)
            if status == .notDetermined {
                AVCaptureDevice.requestAccess(for: .video) { [self] granted in
                    if granted {
                        self.queue.async { [self] in
                            self.configureAndRun(front: front, completion: completion)
                        }
                    } else {
                        completion(false)
                    }
                }
            } else if status == .authorized {
                self.configureAndRun(front: front, completion: completion)
            } else {
                completion(false)
            }
        }
        #endif
    }

    private func configureAndRun(front: Bool, completion: @escaping @Sendable (Bool) -> Void) {
        session.beginConfiguration()
        session.sessionPreset = .high
        for inp in session.inputs {
            session.removeInput(inp)
        }
        let pos: AVCaptureDevice.Position = front ? .front : .back
        let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: pos)
            ?? AVCaptureDevice.default(for: .video)
        if let device,
           let input = try? AVCaptureDeviceInput(device: device),
           session.canAddInput(input) {
            session.addInput(input)
            session.commitConfiguration()
            if !session.isRunning {
                session.startRunning()
            }
            completion(true)
        } else {
            session.commitConfiguration()
            completion(false)
        }
    }

    func stop() {
        queue.async { [self] in
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }
}

@MainActor
private final class DriverLiveCameraPreviewSessionHolder: ObservableObject {
    private let hardware = DriverLiveCameraHardwareBox()
    var session: AVCaptureSession { hardware.session }
    @Published var isUsingFrontCamera: Bool = true
    @Published var cameraAvailable: Bool = false

    func start(front: Bool = true) {
        isUsingFrontCamera = front
        hardware.start(front: front) { [weak self] available in
            Task { @MainActor [weak self] in
                self?.cameraAvailable = available
            }
        }
    }

    func flipCamera() {
        start(front: !isUsingFrontCamera)
    }

    func stop() {
        hardware.stop()
    }
}

private struct DriverLiveCameraPreviewLayer: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewUIView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.backgroundColor = .black
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {
        if uiView.previewLayer.session !== session {
            uiView.previewLayer.session = session
        }
    }
}

private enum DriverLiveStageMode: String, CaseIterable, Identifiable {
    case solo = "solo"
    case multiGuest = "multi_guest"
    case pkBattle = "pk_battle"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .solo: return "Solo"
        case .multiGuest: return "4-Seat Co-Host"
        case .pkBattle: return "PK Battle"
        }
    }

    var icon: String {
        switch self {
        case .solo: return "video.fill"
        case .multiGuest: return "rectangle.grid.2x2.fill"
        case .pkBattle: return "bolt.horizontal.fill"
        }
    }
}

private struct DriverLiveCoHostSeat: Identifiable {
    let id: Int
    var guestName: String?
    var isMuted: Bool = false
    var isConnected: Bool = false
}

private struct DriverLiveViewerComment: Identifiable {
    let id = UUID()
    let author: String
    let body: String
    let isReaction: Bool
}

struct DriverLiveBroadcastPreviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var cameraHolder = DriverLiveCameraPreviewSessionHolder()
    @State private var streamTitle: String = ""
    @State private var stageMode: DriverLiveStageMode = .solo
    @State private var isBroadcasting: Bool = false
    @State private var isTransitioningLive: Bool = false
    @State private var elapsedSeconds: Int = 0
    @State private var timerTask: Task<Void, Never>? = nil

    // Real Live Studio Session State
    @State private var sessionId: Int = 0
    @State private var sessionUuid: String = ""
    @State private var sessionSlug: String = ""
    @State private var liveError: String? = nil
    @State private var liveStatusBanner: String? = nil

    // Multi-Guest 4-Seat Co-Host Grid State
    @State private var coHostSeats: [DriverLiveCoHostSeat] = [
        DriverLiveCoHostSeat(id: 1, guestName: "You (Host)", isMuted: false, isConnected: true),
        DriverLiveCoHostSeat(id: 2, guestName: nil, isMuted: false, isConnected: false),
        DriverLiveCoHostSeat(id: 3, guestName: nil, isMuted: false, isConnected: false),
        DriverLiveCoHostSeat(id: 4, guestName: nil, isMuted: false, isConnected: false)
    ]

    // PK Battle Split-Screen Scoreboard State
    @State private var pkRelayToken: String = ""
    @State private var isRequestingPkToken: Bool = false
    @State private var hostPkScore: Int = 0
    @State private var opponentPkScore: Int = 0
    @State private var pkOpponentName: String = "Awaiting Challenger"

    // Live Viewer Comments (`watch/{slug}/interact`)
    @State private var viewerComments: [DriverLiveViewerComment] = []
    @State private var commentDraft: String = ""
    @State private var isSendingComment: Bool = false

    private var formattedTimer: String {
        String(format: "%02d:%02d", elapsedSeconds / 60, elapsedSeconds % 60)
    }

    private var activeSessionTargetKey: String {
        if sessionId > 0 { return "\(sessionId)" }
        if !sessionUuid.isEmpty { return sessionUuid }
        return sessionSlug
    }

    private var activeWatchSlug: String {
        if !sessionSlug.isEmpty { return sessionSlug }
        if !sessionUuid.isEmpty { return sessionUuid }
        return sessionId > 0 ? "\(sessionId)" : ""
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                stageContentView

                LinearGradient(
                    colors: [Color.black.opacity(0.68), Color.clear, Color.black.opacity(0.84)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)

                VStack(spacing: 10) {
                    // Top Status + Camera Controls
                    HStack {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(isBroadcasting ? DriverPalette.danger : Color.gray)
                                .frame(width: 8, height: 8)
                            Text(isBroadcasting ? "LIVE • \(formattedTimer)" : "READY")
                                .font(.caption.weight(.heavy))
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.65))
                        .clipShape(Capsule())

                        if !sessionSlug.isEmpty && isBroadcasting {
                            Text("#\(sessionSlug)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.white.opacity(0.75))
                                .lineLimit(1)
                        }

                        Spacer()

                        Button {
                            cameraHolder.flipCamera()
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
                                .font(.subheadline.bold())
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(Color.black.opacity(0.65))
                                .clipShape(Circle())
                        }
                    }

                    // Mode Selector: Solo | 4-Seat Co-Host | PK Battle
                    HStack(spacing: 6) {
                        ForEach(DriverLiveStageMode.allCases) { mode in
                            let selected = stageMode == mode
                            Button {
                                stageMode = mode
                                if isBroadcasting && mode == .pkBattle && pkRelayToken.isEmpty {
                                    Task { await requestPkRelayToken() }
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: mode.icon)
                                        .font(.caption2.bold())
                                    Text(mode.title)
                                        .font(.caption2.weight(.bold))
                                }
                                .foregroundStyle(selected ? .black : .white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(selected ? DriverPalette.gold : Color.black.opacity(0.55))
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if let liveError {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(DriverPalette.danger)
                            Text(liveError)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                            Spacer()
                            Button { self.liveError = nil } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2.bold())
                                    .foregroundStyle(.white.opacity(0.7))
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(DriverPalette.danger.opacity(0.32))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    } else if let liveStatusBanner {
                        Text(liveStatusBanner)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(DriverPalette.emerald)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.65))
                            .clipShape(Capsule())
                    }

                    Spacer()

                    // Live Viewer Comments Feed
                    if !viewerComments.isEmpty {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 6) {
                                ForEach(viewerComments.suffix(8)) { item in
                                    HStack(spacing: 6) {
                                        Text(item.author)
                                            .font(.caption2.weight(.heavy))
                                            .foregroundStyle(DriverPalette.gold)
                                        Text(item.body)
                                            .font(.caption2)
                                            .foregroundStyle(.white)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.black.opacity(0.55))
                                    .clipShape(Capsule())
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 130)
                    }

                    // Live Comment Input + Reaction Bar (when Live)
                    if isBroadcasting {
                        HStack(spacing: 8) {
                            TextField("Send live comment to viewers...", text: $commentDraft)
                                .font(.caption)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background(Color.white.opacity(0.16))
                                .foregroundStyle(.white)
                                .clipShape(Capsule())

                            Button {
                                Task { await sendViewerInteraction(type: "comment", comment: commentDraft) }
                            } label: {
                                Image(systemName: "paperplane.fill")
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
                                    .frame(width: 34, height: 34)
                                    .background(DriverPalette.teal)
                                    .clipShape(Circle())
                            }
                            .disabled(isSendingComment || commentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            Button {
                                Task { await sendViewerInteraction(type: "like", comment: "❤️") }
                            } label: {
                                Image(systemName: "heart.fill")
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
                                    .frame(width: 34, height: 34)
                                    .background(DriverPalette.coral)
                                    .clipShape(Circle())
                            }
                        }
                    } else {
                        TextField("Enter live fleet update title...", text: $streamTitle)
                            .padding(12)
                            .background(Color.white.opacity(0.14))
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }

                    DriverPrimaryButton(
                        title: isTransitioningLive
                            ? (isBroadcasting ? "Ending Broadcast..." : "Starting Live Session...")
                            : (isBroadcasting ? "End Live Broadcast" : "Go Live Now"),
                        icon: isBroadcasting ? "stop.circle.fill" : "dot.radiowaves.left.and.right",
                        isLoading: isTransitioningLive
                    ) {
                        Task { await toggleBroadcast() }
                    }
                }
                .padding(16)
            }
            .navigationTitle("Live Studio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        Task {
                            await endRemoteSessionIfActive()
                            stopLocalTimerAndCamera()
                            dismiss()
                        }
                    }
                }
            }
            .onAppear {
                cameraHolder.start(front: true)
            }
            .onDisappear {
                Task {
                    await endRemoteSessionIfActive()
                    stopLocalTimerAndCamera()
                }
            }
        }
    }

    @ViewBuilder
    private var stageContentView: some View {
        switch stageMode {
        case .solo:
            cameraPreviewOrFallback
                .ignoresSafeArea()

        case .multiGuest:
            VStack(spacing: 8) {
                Spacer(minLength: 92)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(coHostSeats) { seat in
                        ZStack(alignment: .bottomLeading) {
                            if seat.id == 1 {
                                cameraPreviewOrFallback
                                    .frame(height: 185)
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                            } else {
                                RoundedRectangle(cornerRadius: 14)
                                    .fill(Color.white.opacity(0.08))
                                    .frame(height: 185)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14)
                                            .stroke(seat.isConnected ? DriverPalette.emerald.opacity(0.7) : Color.white.opacity(0.18), lineWidth: 1)
                                    )
                                    .overlay {
                                        if seat.isConnected {
                                            VStack(spacing: 8) {
                                                Image(systemName: "person.wave.2.fill")
                                                    .font(.title2)
                                                    .foregroundStyle(DriverPalette.emerald)
                                                Text(seat.guestName ?? "Co-Host #\(seat.id)")
                                                    .font(.caption.bold())
                                                    .foregroundStyle(.white)
                                                HStack(spacing: 8) {
                                                    Button(seat.isMuted ? "Unmute" : "Mute") {
                                                        Task { await performSeatAction(seatId: seat.id, action: seat.isMuted ? "unmute_guest" : "mute_guest") }
                                                    }
                                                    .font(.caption2.bold())
                                                    .padding(.horizontal, 8)
                                                    .padding(.vertical, 4)
                                                    .background(Color.black.opacity(0.6))
                                                    .clipShape(Capsule())

                                                    Button("Remove") {
                                                        Task { await performSeatAction(seatId: seat.id, action: "remove_guest") }
                                                    }
                                                    .font(.caption2.bold())
                                                    .foregroundStyle(DriverPalette.danger)
                                                    .padding(.horizontal, 8)
                                                    .padding(.vertical, 4)
                                                    .background(Color.black.opacity(0.6))
                                                    .clipShape(Capsule())
                                                }
                                            }
                                        } else {
                                            Button {
                                                Task { await performSeatAction(seatId: seat.id, action: "invite_guest") }
                                            } label: {
                                                VStack(spacing: 6) {
                                                    Image(systemName: "person.badge.plus")
                                                        .font(.title2)
                                                        .foregroundStyle(DriverPalette.gold)
                                                    Text("Seat \(seat.id) • Invite Co-Host")
                                                        .font(.caption2.bold())
                                                        .foregroundStyle(.white.opacity(0.85))
                                                }
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                            }

                            Text(seat.id == 1 ? "HOST • YOU" : (seat.isConnected ? "SEAT \(seat.id)" : "OPEN SEAT \(seat.id)"))
                                .font(.system(size: 10, weight: .heavy))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.black.opacity(0.65))
                                .clipShape(Capsule())
                                .padding(8)
                        }
                    }
                }
                .padding(.horizontal, 14)
                Spacer()
            }

        case .pkBattle:
            VStack(spacing: 10) {
                Spacer(minLength: 92)

                // PK Battle Scoreboard
                VStack(spacing: 6) {
                    HStack {
                        Text("YOU • \(hostPkScore)")
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(DriverPalette.teal)
                        Spacer()
                        Text("PK BATTLE")
                            .font(.caption2.weight(.heavy))
                            .foregroundStyle(DriverPalette.gold)
                        Spacer()
                        Text("\(opponentPkScore) • \(pkOpponentName.uppercased())")
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(DriverPalette.coral)
                            .lineLimit(1)
                    }

                    GeometryReader { geo in
                        let total = max(1, hostPkScore + opponentPkScore)
                        let hostRatio = hostPkScore == 0 && opponentPkScore == 0 ? 0.5 : CGFloat(hostPkScore) / CGFloat(total)
                        HStack(spacing: 0) {
                            Rectangle()
                                .fill(DriverPalette.teal)
                                .frame(width: max(12, geo.size.width * hostRatio))
                            Rectangle()
                                .fill(DriverPalette.coral)
                        }
                        .clipShape(Capsule())
                    }
                    .frame(height: 10)
                }
                .padding(.horizontal, 16)

                // Split-Screen 50/50 Stage
                HStack(spacing: 6) {
                    ZStack(alignment: .bottomLeading) {
                        cameraPreviewOrFallback
                            .frame(maxWidth: .infinity)
                            .frame(height: 290)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        Text("HOST")
                            .font(.caption2.weight(.heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(DriverPalette.teal.opacity(0.85))
                            .clipShape(Capsule())
                            .padding(8)
                    }

                    ZStack(alignment: .bottomLeading) {
                        RoundedRectangle(cornerRadius: 14)
                            .fill(Color.white.opacity(0.08))
                            .frame(maxWidth: .infinity)
                            .frame(height: 290)
                            .overlay(
                                RoundedRectangle(cornerRadius: 14)
                                    .stroke(DriverPalette.coral.opacity(0.55), lineWidth: 1)
                            )
                            .overlay {
                                VStack(spacing: 10) {
                                    Image(systemName: "bolt.shield.fill")
                                        .font(.system(size: 30))
                                        .foregroundStyle(DriverPalette.coral)
                                    Text(pkRelayToken.isEmpty ? "PK Relay Ready" : "Relay Active")
                                        .font(.caption.bold())
                                        .foregroundStyle(.white)
                                    if !pkRelayToken.isEmpty {
                                        Text("Token: \(pkRelayToken.prefix(12))…")
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(DriverPalette.gold)
                                    }
                                    Button {
                                        Task { await requestPkRelayToken() }
                                    } label: {
                                        Text(isRequestingPkToken ? "Requesting…" : (pkRelayToken.isEmpty ? "Start PK Relay" : "Refresh PK Token"))
                                            .font(.caption2.bold())
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 7)
                                            .background(DriverPalette.coral)
                                            .clipShape(Capsule())
                                    }
                                    .disabled(isRequestingPkToken)
                                }
                                .padding(10)
                            }
                        Text("PK CHALLENGER")
                            .font(.caption2.weight(.heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(DriverPalette.coral.opacity(0.85))
                            .clipShape(Capsule())
                            .padding(8)
                    }
                }
                .padding(.horizontal, 14)
                Spacer()
            }
        }
    }

    @ViewBuilder
    private var cameraPreviewOrFallback: some View {
        if cameraHolder.cameraAvailable {
            DriverLiveCameraPreviewLayer(session: cameraHolder.session)
        } else {
            ZStack {
                Color.black.opacity(0.85)
                VStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(DriverPalette.coral.opacity(0.20))
                            .frame(width: 68, height: 68)
                        Image(systemName: "video.fill")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(DriverPalette.coral)
                    }
                    Text("Live Camera Preview")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                    Text("Physical iOS devices stream live front/back video.")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.72))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
            }
        }
    }

    private func toggleBroadcast() async {
        guard !isTransitioningLive else { return }
        if isBroadcasting {
            await endRemoteSessionIfActive()
            return
        }
        await startRemoteLiveSession()
    }

    private func startRemoteLiveSession() async {
        isTransitioningLive = true
        liveError = nil
        liveStatusBanner = nil
        defer { isTransitioningLive = false }

        let cleanTitle = streamTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let hostName = DriverSessionStore.shared.name.isEmpty ? "Lipslay Captain" : DriverSessionStore.shared.name
        let resolvedTitle = cleanTitle.isEmpty ? "\(hostName) Live Dispatch" : cleanTitle
        let payload: [String: Any] = [
            "title": resolvedTitle,
            "mode": stageMode.rawValue,
            "stage_mode": stageMode.rawValue,
            "is_multi_guest": stageMode == .multiGuest,
            "is_pk": stageMode == .pkBattle
        ]

        do {
            let res: DriverJSON
            do {
                res = try await DriverApiClient.shared.post("/v1/universal/partner-network/live-studio/sessions", body: payload)
            } catch let DriverApiError.message(msg, code) where code != 401 && code != 403 && code != 0 {
                _ = msg
                res = try await DriverApiClient.shared.post("/v1/universal/partner-network/live-studio/start", body: payload)
            }

            let sessionObj = res.object("session") ?? res.object("data") ?? res
            let sid = sessionObj.int("id", fallback: res.int("session_id"))
            let suuid = sessionObj.string("uuid", fallback: res.string("session_uuid"))
            let sslug = sessionObj.string("slug", fallback: res.string("slug", fallback: suuid.isEmpty ? (sid > 0 ? "\(sid)" : "") : suuid))
            let token = sessionObj.string("pk_relay_token", fallback: res.string("pk_relay_token"))

            guard sid > 0 || !suuid.isEmpty || !sslug.isEmpty else {
                throw DriverApiError.message(res.string("message", fallback: "Server did not return a live session identifier."), 422)
            }

            sessionId = sid
            sessionUuid = suuid
            sessionSlug = sslug
            if !token.isEmpty { pkRelayToken = token }
            isBroadcasting = true
            elapsedSeconds = 0
            startElapsedTimer()
            liveStatusBanner = "Live session started!"

            if stageMode == .pkBattle && pkRelayToken.isEmpty {
                await requestPkRelayToken()
            }
        } catch {
            liveError = error.localizedDescription
        }
    }

    private func endRemoteSessionIfActive() async {
        guard isBroadcasting else { return }
        let targetKey = activeSessionTargetKey
        isTransitioningLive = true
        defer { isTransitioningLive = false }

        if !targetKey.isEmpty {
            do {
                _ = try await DriverApiClient.shared.post(
                    "/v1/universal/partner-network/live-studio/sessions/\(targetKey)/action",
                    body: ["action": "end"]
                )
            } catch {
                liveError = error.localizedDescription
            }
        }
        stopBroadcastTimerOnly()
        isBroadcasting = false
        sessionId = 0
        sessionUuid = ""
        sessionSlug = ""
    }

    private func performSeatAction(seatId: Int, action: String) async {
        liveError = nil
        if isBroadcasting, !activeSessionTargetKey.isEmpty {
            do {
                _ = try await DriverApiClient.shared.post(
                    "/v1/universal/partner-network/live-studio/sessions/\(activeSessionTargetKey)/action",
                    body: ["action": action, "seat": seatId, "seat_index": seatId]
                )
            } catch {
                liveError = error.localizedDescription
                return
            }
        } else if !isBroadcasting {
            liveError = "Go Live first to invite or manage co-host seats."
            return
        }

        if let idx = coHostSeats.firstIndex(where: { $0.id == seatId }) {
            switch action {
            case "invite_guest":
                coHostSeats[idx].isConnected = true
                coHostSeats[idx].guestName = "Co-Host #\(seatId) Invited"
                coHostSeats[idx].isMuted = false
            case "remove_guest":
                coHostSeats[idx].isConnected = false
                coHostSeats[idx].guestName = nil
                coHostSeats[idx].isMuted = false
            case "mute_guest":
                coHostSeats[idx].isMuted = true
            case "unmute_guest":
                coHostSeats[idx].isMuted = false
            default:
                break
            }
        }
    }

    private func requestPkRelayToken() async {
        guard isBroadcasting, !activeSessionTargetKey.isEmpty else {
            liveError = "Go Live first to request a PK Relay token."
            return
        }
        isRequestingPkToken = true
        liveError = nil
        defer { isRequestingPkToken = false }

        do {
            let res: DriverJSON
            do {
                res = try await DriverApiClient.shared.post(
                    "/v1/universal/partner-network/live-studio/sessions/\(activeSessionTargetKey)/pk-relay-token",
                    body: ["action": "pk-relay-token"]
                )
            } catch let DriverApiError.message(_, code) where code != 401 && code != 403 && code != 0 {
                res = try await DriverApiClient.shared.post(
                    "/v1/universal/partner-network/live-studio/sessions/\(activeSessionTargetKey)/action",
                    body: ["action": "pk-relay-token"]
                )
            }

            let dataObj = res.object("data") ?? res
            let token = dataObj.string("pk_relay_token", fallback: dataObj.string("token", fallback: res.string("pk_relay_token")))
            pkRelayToken = token.isEmpty ? "pk-relay-active" : token
            let opp = dataObj.string("opponent_name", fallback: pkOpponentName)
            if !opp.isEmpty { pkOpponentName = opp }
            hostPkScore = dataObj.int("host_score", fallback: hostPkScore)
            opponentPkScore = dataObj.int("opponent_score", fallback: opponentPkScore)
            liveStatusBanner = "PK Battle Relay Token active!"
        } catch {
            liveError = error.localizedDescription
        }
    }

    private func sendViewerInteraction(type: String, comment: String) async {
        let slug = activeWatchSlug
        guard isBroadcasting, !slug.isEmpty else {
            liveError = "Start Live session first to send comments or reactions."
            return
        }
        let clean = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }

        isSendingComment = true
        if type == "comment" {
            commentDraft = ""
        }
        defer { isSendingComment = false }

        do {
            var body: [String: Any] = [
                "type": type,
                "action": type
            ]
            if type == "comment" {
                body["comment"] = clean
                body["message"] = clean
            } else {
                body["reaction"] = clean
            }
            _ = try await DriverApiClient.shared.post(
                "/v1/universal/partner-network/live-studio/watch/\(slug)/interact",
                body: body
            )
            let authorName = DriverSessionStore.shared.name.isEmpty ? "Host" : DriverSessionStore.shared.name
            viewerComments.append(DriverLiveViewerComment(author: authorName, body: clean, isReaction: type != "comment"))
        } catch {
            liveError = error.localizedDescription
        }
    }

    private func startElapsedTimer() {
        timerTask?.cancel()
        timerTask = Task { @MainActor in
            while !Task.isCancelled && isBroadcasting {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if isBroadcasting {
                    elapsedSeconds += 1
                }
            }
        }
    }

    private func stopBroadcastTimerOnly() {
        timerTask?.cancel()
        timerTask = nil
    }

    private func stopLocalTimerAndCamera() {
        stopBroadcastTimerOnly()
        isBroadcasting = false
        cameraHolder.stop()
    }
}
