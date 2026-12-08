import SwiftUI
import PhotosUI
import AVKit
import AVFoundation

// MARK: - LOCK-151 & LOCK-153: Staff Reel Media Quality & Video Detection Helper

enum StaffReelMediaHelper {
    static func upgradeReelImageUrlToMaxQuality(_ rawUrl: String, hdEnabled: Bool = true) -> String {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        var upgraded = StaffMediaURL.resolve(trimmed)
        if hdEnabled && (upgraded.contains("unsplash.com") || upgraded.contains("images.pexels.com") || upgraded.contains("lipslay")) {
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
        if lowerType == "video" || lower.hasSuffix(".mp4") || lower.hasSuffix(".mov") || lower.hasSuffix(".m3u8") || lower.contains("/reels/") {
            return true
        }
        return false
    }
}

// MARK: - Looping Full-Bleed AVPlayer Layer for Vertical Paging Feed

struct StaffLoopingReelVideoLayer: UIViewRepresentable {
    let player: AVPlayer

    final class PlayerContainerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> PlayerContainerView {
        let view = PlayerContainerView()
        view.backgroundColor = .black
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }
}

// MARK: - Zero-Tolerance Creator Media & Content Safety Policy Gate Sheet

struct StaffReelsCreatorPolicyGateSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onAccepted: () -> Void
    @State private var isAccepting = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 34))
                            .foregroundStyle(StaffTheme.gold)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("UAE Creator & Zero-Tolerance Policy")
                                .font(.headline.weight(.heavy))
                                .foregroundStyle(.white)
                            Text("Mandatory before publishing Reels or Portfolio Media")
                                .font(.caption)
                                .foregroundStyle(StaffTheme.textMuted)
                        }
                    }

                    policyPoint(
                        title: "1. Salon, Beauty & Wellness Content Only",
                        detail: "Only authentic hair, makeup, nails, bridal, lashes, skincare, spa, and grooming transformations may be uploaded."
                    )
                    policyPoint(
                        title: "2. Zero Adult, Explicit, or Abusive Media",
                        detail: "Strictly adhere to UAE Media Regulatory & Apple App Store Guideline 1.2 standards. Violating accounts are permanently suspended."
                    )
                    policyPoint(
                        title: "3. Zero-Bypass Anti-Circumvention Rule",
                        detail: "Never include personal phone numbers, WhatsApp links, Telegram handles, or external payment QR codes in captions, audio, or video overlays."
                    )
                    policyPoint(
                        title: "4. Client Consent & Privacy",
                        detail: "Ensure you have client permission before filming recognizable faces during home or salon treatments."
                    )

                    if let err = errorMessage {
                        Text(err)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(StaffPalette.danger)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(StaffPalette.danger.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    Button {
                        guard !isAccepting else { return }
                        isAccepting = true
                        errorMessage = nil
                        Task {
                            do {
                                try await StaffLegalPolicyService.accept()
                                isAccepting = false
                                dismiss()
                                onAccepted()
                            } catch {
                                isAccepting = false
                                errorMessage = (error as? StaffApiError)?.message ?? error.localizedDescription
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if isAccepting {
                                ProgressView().tint(.black)
                            } else {
                                Text("I Agree & Accept Creator Policy")
                                    .font(.subheadline.weight(.bold))
                            }
                        }
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(StaffTheme.gold)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .disabled(isAccepting)
                    .padding(.top, 8)
                }
                .padding(20)
            }
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationTitle("Creator Guidelines")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func policyPoint(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(StaffTheme.gold)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.9))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Salon Music Library Picker Sheet

struct StaffSalonMusicTrack: Identifiable, Hashable {
    let id: String
    let title: String
    let artist: String
    let durationLabel: String
    let mood: String
}

struct StaffMusicLibraryPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var selectedTrack: StaffSalonMusicTrack?

    @State private var tracks: [StaffSalonMusicTrack] = []
    @State private var searchQuery: String = ""
    @State private var isLoadingTracks: Bool = true

    private var filteredTracks: [StaffSalonMusicTrack] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return tracks }
        return tracks.filter {
            $0.title.localizedCaseInsensitiveContains(q)
                || $0.artist.localizedCaseInsensitiveContains(q)
                || $0.mood.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(StaffTheme.textMuted)
                    TextField("Search tracks, artists, or moods...", text: $searchQuery)
                        .font(.subheadline)
                        .foregroundStyle(StaffTheme.ink)
                        .autocorrectionDisabled()
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(StaffTheme.textMuted)
                        }
                    }
                }
                .padding(10)
                .background(StaffTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                List {
                    Section("Royalty-Free UAE Salon Soundtrack") {
                        Button {
                            selectedTrack = nil
                            dismiss()
                        } label: {
                            HStack {
                                Image(systemName: "waveform.slash")
                                    .foregroundStyle(StaffTheme.textMuted)
                                Text("Original Camera Audio Only")
                                    .foregroundStyle(.white)
                                Spacer()
                                if selectedTrack == nil {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(StaffTheme.emerald)
                                }
                            }
                        }
                        .listRowBackground(StaffTheme.surface)

                        if isLoadingTracks {
                            HStack(spacing: 10) {
                                ProgressView().tint(StaffTheme.gold)
                                Text("Loading salon music library...")
                                    .font(.caption)
                                    .foregroundStyle(StaffTheme.textMuted)
                            }
                            .listRowBackground(StaffTheme.surface)
                        } else if filteredTracks.isEmpty {
                            Text(searchQuery.isEmpty ? "No soundtrack tracks available right now." : "No tracks match \"\(searchQuery)\".")
                                .font(.caption)
                                .foregroundStyle(StaffTheme.textMuted)
                                .listRowBackground(StaffTheme.surface)
                        } else {
                            ForEach(filteredTracks) { track in
                                let chosen = selectedTrack?.id == track.id
                                Button {
                                    selectedTrack = track
                                    dismiss()
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "music.quarternote.3")
                                            .font(.headline)
                                            .foregroundStyle(.black)
                                            .frame(width: 36, height: 36)
                                            .background(StaffTheme.gold)
                                            .clipShape(Circle())

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(track.title)
                                                .font(.subheadline.weight(.bold))
                                                .foregroundStyle(.white)
                                            Text("\(track.artist) • \(track.mood) • \(track.durationLabel)")
                                                .font(.caption2)
                                                .foregroundStyle(StaffTheme.textMuted)
                                        }
                                        Spacer()
                                        if chosen {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(StaffTheme.emerald)
                                        }
                                    }
                                }
                                .listRowBackground(StaffTheme.surface)
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationTitle("Salon Music Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                isLoadingTracks = true
                defer { isLoadingTracks = false }
                let routes = ["reels/music-library", "discover/music-library"]
                for route in routes {
                    if let res = try? await StaffAPIClient.shared.get(route) {
                        let remote = res.dictArray("tracks").isEmpty ? res.dictArray("data") : res.dictArray("tracks")
                        if !remote.isEmpty {
                            tracks = remote.map {
                                StaffSalonMusicTrack(
                                    id: $0.string("id", fallback: UUID().uuidString),
                                    title: $0.string("title", fallback: "Salon Track"),
                                    artist: $0.string("artist", fallback: "Lipslay Studio"),
                                    durationLabel: $0.string("duration", fallback: "0:30"),
                                    mood: $0.string("category", fallback: "Beauty")
                                )
                            }
                            break
                        }
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - Main Reels Feed & Creator Studio View (`StaffReelsStudioView`)

struct StaffReelsStudioView: View {
    var isTabActive: Bool = true

    @Environment(StaffAuthStore.self) private var auth
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("staff_reels_hd_enabled") private var isHdEnabled: Bool = true

    @State private var selectedTab: String = "Feed" // "Feed" or "Studio"
    @State private var feedSubMode: String = "For You" // "For You" or "Following"
    @State private var feedReels: [[String: Any]] = []
    @State private var ownReels: [[String: Any]] = []
    @State private var isLoading = true
    @State private var activePageIndex: Int? = 0
    @State private var isMuted: Bool = false

    // Interactive Social States
    @State private var likedReelIds: Set<Int> = []
    @State private var savedReelIds: Set<Int> = []
    @State private var followedCreatorIds: Set<Int> = []
    @State private var blockedReelIds: Set<Int> = []

    // Sheets & Legal Gate
    @State private var showLegalGateSheet = false
    @State private var isCheckingLegalStatus = false
    @State private var pendingActionAfterLegalGate: String = ""
    @State private var showUploadSheet = false
    @State private var showCameraDirect = false
    @State private var showLiveStageSheet = false
    @State private var showGiftsSheet = false
    @State private var activeGiftReelId: Int = 0
    @State private var activeCommentReelId: Int?
    @State private var managingOwnReel: [String: Any]?
    @State private var studioToast: String?

    init(isTabActive: Bool = true) {
        self.isTabActive = isTabActive
    }

    private var isAnySheetOpen: Bool {
        showLegalGateSheet || showUploadSheet || showCameraDirect || showLiveStageSheet || showGiftsSheet || activeCommentReelId != nil || managingOwnReel != nil
    }

    private var displayedFeedReels: [[String: Any]] {
        if feedSubMode == "Following" {
            return feedReels.filter { r in
                let uid = creatorUserId(for: r)
                return followedCreatorIds.contains(uid) || r.bool("is_following")
            }
        }
        return feedReels
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                Color.black.ignoresSafeArea()

                if selectedTab == "Feed" {
                    verticalDiscoveryFeed
                } else {
                    creatorStudioView
                }

                topOverlayHeaderBar
            }
            .toolbar(.hidden, for: .navigationBar)
            .onReceive(NotificationCenter.default.publisher(for: .staffModerationDidChange)) { _ in
                filterBlockedFromFeed()
            }
            .sheet(isPresented: $showLegalGateSheet) {
                StaffReelsCreatorPolicyGateSheet {
                    if pendingActionAfterLegalGate == "camera" {
                        showCameraDirect = true
                    } else {
                        showUploadSheet = true
                    }
                    pendingActionAfterLegalGate = ""
                }
            }
            .sheet(isPresented: $showUploadSheet) {
                StaffUploadReelSheet {
                    Task { await loadAllReels() }
                }
            }
            .fullScreenCover(isPresented: $showCameraDirect) {
                StaffCameraStudioSheet(title: "Record Transformation Reel", mode: .photoAndVideo) { captured in
                    showCameraDirect = false
                    Task {
                        await quickPublishCapturedReel(captured)
                    }
                }
            }
            .fullScreenCover(isPresented: $showLiveStageSheet) {
                StaffLiveBroadcastStageSheet()
            }
            .sheet(isPresented: $showGiftsSheet) {
                StaffCreatorGiftsExchangeSheet(targetReelId: activeGiftReelId)
            }
            .sheet(isPresented: Binding(
                get: { activeCommentReelId != nil },
                set: { if !$0 { activeCommentReelId = nil } }
            )) {
                if let rid = activeCommentReelId {
                    StaffReelCommentsSheet(reelId: rid)
                }
            }
            .confirmationDialog(
                "Manage Portfolio Reel",
                isPresented: Binding(
                    get: { managingOwnReel != nil },
                    set: { if !$0 { managingOwnReel = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let reel = managingOwnReel {
                    let rid = reel.int("id")
                    let isPinned = reel.bool("is_pinned")
                    let isHidden = reel.string("visibility").lowercased() == "private" || reel.string("status").lowercased() == "hidden"

                    Button(isPinned ? "Unpin from Storefront" : "📌 Pin to Top of Storefront") {
                        Task { await manageReelAction(reelId: rid, action: isPinned ? "unpin" : "pin", extra: ["is_pinned": !isPinned]) }
                    }
                    Button(isHidden ? "🌍 Publish to Public Feed" : "🙈 Hide from Public Feed") {
                        Task {
                            await manageReelAction(
                                reelId: rid,
                                action: isHidden ? "publish" : "hide",
                                extra: ["visibility": isHidden ? "public" : "private"]
                            )
                        }
                    }
                    Button("🚀 Promote Reel in UAE Feed") {
                        Task { await manageReelAction(reelId: rid, action: "promote") }
                    }
                    Button("Delete Reel", role: .destructive) {
                        Task { await deleteOwnReel(reelId: rid) }
                    }
                    Button("Cancel", role: .cancel) { managingOwnReel = nil }
                }
            }
            .task {
                await loadAllReels()
            }
        }
    }

    private func triggerGatedCreatorAction(_ kind: String) {
        if StaffSessionStore.shared.legalAccepted {
            if kind == "camera" { showCameraDirect = true }
            else { showUploadSheet = true }
            return
        }
        guard !isCheckingLegalStatus else { return }
        isCheckingLegalStatus = true
        Task {
            let accepted = await StaffLegalPolicyService.resolveAccepted()
            isCheckingLegalStatus = false
            if accepted {
                if kind == "camera" { showCameraDirect = true }
                else { showUploadSheet = true }
            } else {
                pendingActionAfterLegalGate = kind
                showLegalGateSheet = true
            }
        }
    }

    private var topOverlayHeaderBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(["Feed", "Studio"], id: \.self) { tab in
                        let active = selectedTab == tab
                        Button {
                            withAnimation(.spring(response: 0.25)) {
                                selectedTab = tab
                            }
                        } label: {
                            Text(tab == "Feed" ? "Discover" : "🎬 Studio (\(ownReels.count))")
                                .font(.caption.weight(.heavy))
                                .foregroundStyle(active ? .black : .white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(active ? StaffTheme.gold : Color.clear)
                                .clipShape(Capsule())
                        }
                    }
                }
                .padding(3)
                .background(Color.black.opacity(0.58))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.2), lineWidth: 1))

                Spacer()

                // ✨ HD Stream Quality Toggle
                Button {
                    isHdEnabled.toggle()
                    showTransientStudioToast(isHdEnabled ? "✨ Max HD 1080p Quality Active" : "Data Saver Stream Active")
                } label: {
                    Text("✨ HD")
                        .font(.system(size: 10, weight: .black))
                        .foregroundStyle(isHdEnabled ? .black : .white.opacity(0.75))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(isHdEnabled ? StaffTheme.gold : Color.black.opacity(0.58))
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(StaffTheme.gold.opacity(0.45), lineWidth: 1))
                }

                Button {
                    showLiveStageSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Circle().fill(.white).frame(width: 6, height: 6)
                        Text("LIVE")
                    }
                    .font(.system(size: 10, weight: .black))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(StaffTheme.rose)
                    .clipShape(Capsule())
                }

                Button {
                    activeGiftReelId = 0
                    showGiftsSheet = true
                } label: {
                    Image(systemName: "gift.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(StaffTheme.gold)
                        .frame(width: 34, height: 34)
                        .background(Color.black.opacity(0.58))
                        .clipShape(Circle())
                        .overlay(Circle().stroke(StaffTheme.gold.opacity(0.4), lineWidth: 1))
                }

                Button {
                    triggerGatedCreatorAction("camera")
                } label: {
                    Image(systemName: "camera.aperture")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.black.opacity(0.58))
                        .clipShape(Circle())
                        .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))
                }

                Button {
                    triggerGatedCreatorAction("upload")
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                        Text("Create")
                    }
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(StaffTheme.rose)
                    .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)

            // For You | Following Sub-Toggle when on Feed
            if selectedTab == "Feed" {
                HStack(spacing: 18) {
                    ForEach(["For You", "Following"], id: \.self) { sub in
                        let selected = feedSubMode == sub
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                feedSubMode = sub
                                activePageIndex = 0
                            }
                        } label: {
                            VStack(spacing: 3) {
                                Text(sub)
                                    .font(.caption.weight(selected ? .heavy : .semibold))
                                    .foregroundStyle(selected ? .white : .white.opacity(0.65))
                                Capsule()
                                    .fill(selected ? StaffTheme.gold : Color.clear)
                                    .frame(width: 24, height: 2.5)
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 16)
                .background(Color.black.opacity(0.35))
                .clipShape(Capsule())
            }

            if let toast = studioToast {
                Text(toast)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(StaffTheme.gold)
                    .clipShape(Capsule())
                    .transition(.opacity)
            }
        }
    }

    // MARK: - Vertical Full-Screen Paging Feed

    private var verticalDiscoveryFeed: some View {
        GeometryReader { geo in
            let list = displayedFeedReels
            if isLoading && feedReels.isEmpty {
                VStack {
                    Spacer()
                    ProgressView().tint(StaffTheme.rose)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if list.isEmpty {
                VStack(spacing: 14) {
                    Spacer()
                    Image(systemName: feedSubMode == "Following" ? "person.2.wave.2.fill" : "play.rectangle.on.rectangle.fill")
                        .font(.system(size: 48))
                        .foregroundStyle(StaffTheme.gold)
                    Text(feedSubMode == "Following" ? "No reels from followed creators yet" : "No transformation reels yet")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Button {
                        if feedSubMode == "Following" {
                            feedSubMode = "For You"
                        } else {
                            triggerGatedCreatorAction("upload")
                        }
                    } label: {
                        Text(feedSubMode == "Following" ? "Explore For You Feed" : "Publish First Reel")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 12)
                            .background(StaffTheme.gold)
                            .clipShape(Capsule())
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(list.enumerated()), id: \.offset) { index, reel in
                            StaffSingleReelPageView(
                                reel: reel,
                                isActive: isTabActive && selectedTab == "Feed" && !isAnySheetOpen && scenePhase == .active && (activePageIndex ?? 0) == index,
                                isHdEnabled: isHdEnabled,
                                isMuted: $isMuted,
                                isLiked: likedReelIds.contains(reel.int("id")) || reel.bool("is_liked"),
                                isSaved: savedReelIds.contains(reel.int("id")) || reel.bool("is_saved"),
                                isFollowing: followedCreatorIds.contains(creatorUserId(for: reel)) || reel.bool("is_following"),
                                onToggleLike: { Task { await toggleLike(reel: reel) } },
                                onToggleSave: { Task { await toggleSave(reel: reel) } },
                                onToggleFollow: { Task { await toggleFollowCreator(reel: reel) } },
                                onOpenComments: { activeCommentReelId = reel.int("id") },
                                onOpenGifts: {
                                    activeGiftReelId = reel.int("id")
                                    showGiftsSheet = true
                                },
                                onManageOwn: isOwnReel(reel) ? { managingOwnReel = reel } : nil,
                                onReportReel: { reason in Task { await reportReel(reel: reel, reason: reason) } },
                                onBlockCreator: { Task { await blockReelCreator(reel: reel) } }
                            )
                            .frame(width: geo.size.width, height: geo.size.height)
                            .id(index)
                            .onAppear {
                                trackReelView(reelId: reel.int("id"))
                                let nextUrls = list.dropFirst(index + 1).prefix(2).map { extractVideoURL($0) }.filter { !$0.isEmpty }
                                StaffVideoCacheManager.shared.prefetch(urls: nextUrls)
                            }
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $activePageIndex)
                .ignoresSafeArea()
            }
        }
        .ignoresSafeArea()
    }

    // MARK: - Creator Studio Grid Tab

    private var creatorStudioView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Color.clear.frame(height: 58)

                let totalViews = ownReels.reduce(0) { $0 + $1.int("views_count", fallback: $1.int("views")) }
                let totalLikes = ownReels.reduce(0) { $0 + $1.int("likes_count", fallback: $1.int("likes")) }

                HStack(spacing: 12) {
                    studioMetricPill(title: "My Reels", value: "\(ownReels.count)", icon: "film.fill", color: StaffTheme.rose)
                    studioMetricPill(title: "Views", value: "\(totalViews)", icon: "eye.fill", color: StaffTheme.gold)
                    studioMetricPill(title: "Likes", value: "\(totalLikes)", icon: "heart.fill", color: StaffTheme.emerald)
                }

                Button {
                    showLiveStageSheet = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.title3)
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(StaffTheme.rose)
                            .clipShape(Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Open Live Camera Stage")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(StaffTheme.ink)
                            Text("Preview front/back camera, mic mute & live session status")
                                .font(.caption2)
                                .foregroundStyle(StaffTheme.textMuted)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffTheme.rose)
                    }
                    .padding(14)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.rose.opacity(0.45), lineWidth: 1))
                }
                .buttonStyle(.plain)

                Button {
                    activeGiftReelId = 0
                    showGiftsSheet = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "sparkles.rectangle.stack.fill")
                            .font(.title3)
                            .foregroundStyle(StaffTheme.gold)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Creator Appreciation & Earned Balance")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(StaffTheme.ink)
                            Text("Send complimentary appreciation reactions & view payout-eligible balance")
                                .font(.caption2)
                                .foregroundStyle(StaffTheme.textMuted)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffTheme.gold)
                    }
                    .padding(14)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.gold.opacity(0.4), lineWidth: 1))
                }
                .buttonStyle(.plain)

                if ownReels.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "video.badge.plus")
                            .font(.system(size: 40))
                            .foregroundStyle(StaffTheme.gold)
                        Text("Your Studio Portfolio is Empty")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Text("Capture 0.5x–3x 720p MP4 salon transformations to appear in the UAE Beauty Discovery Feed.")
                            .font(.caption)
                            .foregroundStyle(StaffTheme.textMuted)
                            .multilineTextAlignment(.center)
                        HStack(spacing: 10) {
                            Button {
                                triggerGatedCreatorAction("camera")
                            } label: {
                                Label("0.5x–3x Camera", systemImage: "camera.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    .background(StaffTheme.gold)
                                    .clipShape(Capsule())
                            }
                            Button {
                                triggerGatedCreatorAction("upload")
                            } label: {
                                Label("Upload Reel", systemImage: "arrow.up.doc.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    .background(StaffTheme.rose)
                                    .clipShape(Capsule())
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(24)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(Array(ownReels.enumerated()), id: \.offset) { _, reel in
                            studioReelCard(reel)
                        }
                    }
                }
            }
            .padding(16)
            .padding(.bottom, 28)
        }
        .background(StaffTheme.background.ignoresSafeArea())
        .refreshable {
            await loadAllReels()
        }
    }

    private func studioMetricPill(title: String, value: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(value)
                .font(.headline.weight(.heavy))
                .foregroundStyle(StaffTheme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(StaffTheme.border, lineWidth: 1))
    }

    private func studioReelCard(_ reel: [String: Any]) -> some View {
        let rid = reel.int("id")
        let rawThumb = reel.string("thumbnail_url", fallback: reel.string("thumb_url", fallback: reel.string("cover_url", fallback: reel.string("image"))))
        let thumb = StaffReelMediaHelper.upgradeReelImageUrlToMaxQuality(rawThumb, hdEnabled: isHdEnabled)
        let caption = reel.string("caption", fallback: reel.string("title", fallback: "Transformation Reel"))
        let views = reel.int("views_count", fallback: reel.int("views"))
        let likes = reel.int("likes_count", fallback: reel.int("likes"))
        let isPinned = reel.bool("is_pinned")
        let isHidden = reel.string("visibility").lowercased() == "private" || reel.string("status").lowercased() == "draft"

        return ZStack(alignment: .bottomLeading) {
            if !thumb.isEmpty, let url = URL(string: thumb) {
                AsyncImage(url: url) { phase in
                    if case .success(let img) = phase {
                        img.resizable().scaledToFill()
                    } else {
                        StaffTheme.surfaceElevated
                    }
                }
                .frame(height: 225)
                .clipped()
            } else {
                ZStack {
                    LinearGradient(colors: [StaffTheme.surfaceElevated, StaffTheme.rose.opacity(0.35)], startPoint: .top, endPoint: .bottom)
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(.white.opacity(0.85))
                }
                .frame(height: 225)
            }

            LinearGradient(colors: [.clear, .black.opacity(0.88)], startPoint: .center, endPoint: .bottom)
                .frame(height: 105)

            HStack {
                if isPinned {
                    Text("📌 Pinned")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(StaffTheme.gold)
                        .clipShape(Capsule())
                } else if isHidden {
                    Text("🙈 Hidden")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.7))
                        .clipShape(Capsule())
                }
                Spacer()
                Button {
                    managingOwnReel = reel
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.caption.weight(.heavy))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(Color.black.opacity(0.6))
                        .clipShape(Circle())
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            VStack(alignment: .leading, spacing: 5) {
                Text(caption)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)

                HStack(spacing: 10) {
                    Label("\(views)", systemImage: "eye.fill")
                        .font(.caption2)
                        .foregroundStyle(StaffTheme.gold)
                    Label("\(likes)", systemImage: "heart.fill")
                        .font(.caption2)
                        .foregroundStyle(StaffTheme.rose)
                    Spacer()
                    Button {
                        activeCommentReelId = rid
                    } label: {
                        Image(systemName: "bubble.right.fill")
                            .font(.caption2)
                            .foregroundStyle(.white)
                    }
                }
            }
            .padding(10)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))
        .onTapGesture {
            managingOwnReel = reel
        }
    }

    // MARK: - Helpers & API Actions

    private func extractVideoURL(_ reel: [String: Any]) -> String {
        reel.string("video_url", fallback: reel.string("file_url", fallback: reel.string("media_url")))
    }

    private func creatorUserId(for reel: [String: Any]) -> Int {
        reel.int("user_id") > 0 ? reel.int("user_id") : (reel.dict("user")?.int("id") ?? reel.dict("creator")?.int("id") ?? 0)
    }

    private func isOwnReel(_ reel: [String: Any]) -> Bool {
        let myId = auth.user?.id ?? StaffSessionStore.shared.userId
        return myId > 0 && creatorUserId(for: reel) == myId
    }

    private func loadAllReels() async {
        isLoading = true
        defer { isLoading = false }

        if let res = try? await StaffAPIClient.shared.get("reels", query: ["page": "1", "per_page": "40", "mine": "0"]) {
            let list = res.dictArray("reels").isEmpty ? res.dictArray("data") : res.dictArray("reels")
            if !list.isEmpty { feedReels = list }
        }
        if feedReels.isEmpty, let res = try? await StaffAPIClient.shared.get("reels/feed") {
            feedReels = res.dictArray("reels").isEmpty ? res.dictArray("data") : res.dictArray("reels")
        }

        if let res = try? await StaffAPIClient.shared.get("staff/reels", query: ["scope": "own"]) {
            let list = res.dictArray("reels").isEmpty ? res.dictArray("data") : res.dictArray("reels")
            if !list.isEmpty { ownReels = list }
        }
        if ownReels.isEmpty, let res = try? await StaffAPIClient.shared.get("reels", query: ["page": "1", "per_page": "40", "mine": "1"]) {
            ownReels = res.dictArray("reels").isEmpty ? res.dictArray("data") : res.dictArray("reels")
        }

        if feedReels.isEmpty && !ownReels.isEmpty {
            feedReels = ownReels
        }
        filterBlockedFromFeed()
    }

    private func filterBlockedFromFeed() {
        let blockedUsers = StaffModerationStore.blockedUserIds()
        feedReels.removeAll { reel in
            let uid = creatorUserId(for: reel)
            let rid = reel.int("id")
            return (uid > 0 && blockedUsers.contains(uid)) || (rid > 0 && blockedReelIds.contains(rid))
        }
    }

    private func showTransientStudioToast(_ msg: String) {
        withAnimation { studioToast = msg }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            if studioToast == msg {
                withAnimation { studioToast = nil }
            }
        }
    }

    private func reportReel(reel: [String: Any], reason: String) async {
        let rid = reel.int("id")
        let uid = creatorUserId(for: reel)
        await StaffModerationStore.reportContent(
            targetType: "reel",
            targetId: rid > 0 ? "\(rid)" : "unknown",
            reportedUserId: uid,
            reason: reason
        )
        await MainActor.run {
            showTransientStudioToast("Reported (\(reason)). Our safety team will review within 24h.")
        }
    }

    private func blockReelCreator(reel: [String: Any]) async {
        let uid = creatorUserId(for: reel)
        let rid = reel.int("id")
        await MainActor.run {
            if rid > 0 { blockedReelIds.insert(rid) }
            StaffModerationStore.setBlocked(blocked: true, userId: uid)
            filterBlockedFromFeed()
            showTransientStudioToast("Creator blocked and content hidden.")
        }
        if uid > 0 {
            await StaffModerationStore.syncBlockServer(userId: uid, blocked: true, reason: "blocked_from_reels")
        }
    }

    private func trackReelView(reelId: Int) {
        guard reelId > 0 else { return }
        Task {
            _ = try? await StaffAPIClient.shared.post("reels/\(reelId)/view")
        }
    }

    private func toggleLike(reel: [String: Any]) async {
        let rid = reel.int("id")
        guard rid > 0 else { return }
        if likedReelIds.contains(rid) {
            likedReelIds.remove(rid)
        } else {
            likedReelIds.insert(rid)
        }
        _ = try? await StaffAPIClient.shared.post("reels/\(rid)/like")
        _ = try? await StaffAPIClient.shared.post("discover/reels/\(rid)/like")
    }

    private func toggleSave(reel: [String: Any]) async {
        let rid = reel.int("id")
        guard rid > 0 else { return }
        if savedReelIds.contains(rid) {
            savedReelIds.remove(rid)
        } else {
            savedReelIds.insert(rid)
        }
        _ = try? await StaffAPIClient.shared.post("reels/\(rid)/save")
        _ = try? await StaffAPIClient.shared.post("discover/reels/\(rid)/save")
    }

    // Primary POST /experts/{id}/follow + fallback POST /v1/users/{id}/follow
    private func toggleFollowCreator(reel: [String: Any]) async {
        let uid = creatorUserId(for: reel)
        guard uid > 0 else { return }
        if followedCreatorIds.contains(uid) {
            followedCreatorIds.remove(uid)
        } else {
            followedCreatorIds.insert(uid)
        }
        if let _ = try? await StaffAPIClient.shared.post("experts/\(uid)/follow") {
            return
        }
        _ = try? await StaffAPIClient.shared.post("v1/users/\(uid)/follow")
    }

    private func manageReelAction(reelId: Int, action: String, extra: [String: Any] = [:]) async {
        guard reelId > 0 else { return }
        var body: [String: Any] = ["action": action]
        for (k, v) in extra { body[k] = v }
        _ = try? await StaffAPIClient.shared.post("discover/reels/\(reelId)", body: body)
        studioToast = "Reel updated (\(action.capitalized))"
        await loadAllReels()
    }

    private func deleteOwnReel(reelId: Int) async {
        guard reelId > 0 else { return }
        var deleted = false
        var lastError: Error?
        do {
            _ = try await StaffAPIClient.shared.post("staff/reels/\(reelId)/delete")
            deleted = true
        } catch {
            lastError = error
            do {
                _ = try await StaffAPIClient.shared.delete("staff/reels/\(reelId)")
                deleted = true
            } catch {
                lastError = error
            }
        }
        if deleted {
            ownReels.removeAll { $0.int("id") == reelId }
            feedReels.removeAll { $0.int("id") == reelId }
            showTransientStudioToast("Reel deleted")
        } else {
            showTransientStudioToast((lastError as? StaffApiError)?.message ?? "Could not delete reel. Please try again.")
        }
    }

    private func quickPublishCapturedReel(_ media: StaffCapturedMedia) async {
        studioToast = "Uploading 720p MP4 reel..."
        var files: [StaffMultipartFile] = [
            StaffMultipartFile(field: "file", fileName: media.fileName, mimeType: media.mimeType, data: media.data)
        ]
        if let thumb = media.thumbnailData {
            files.append(StaffMultipartFile(field: "thumb", fileName: "thumb_\(Int(Date().timeIntervalSince1970)).jpg", mimeType: "image/jpeg", data: thumb))
        }
        do {
            _ = try await StaffAPIClient.shared.uploadMultipartFiles(
                "reels",
                fields: [
                    "title": "Salon Transformation ✨",
                    "caption": "Fresh transformation by \(auth.user?.name ?? "Lipslay Specialist") ✨",
                    "tags": "#lipslay #uaebeauty",
                    "visibility": "public"
                ],
                files: files
            )
            showTransientStudioToast("Reel published!")
            await loadAllReels()
        } catch {
            showTransientStudioToast((error as? StaffApiError)?.message ?? "Failed to upload reel. Please try again.")
        }
    }
}

// MARK: - Single Full-Screen Paging Reel Item (`StaffSingleReelPageView`)

private struct StaffSingleReelPageView: View {
    let reel: [String: Any]
    let isActive: Bool
    let isHdEnabled: Bool
    @Binding var isMuted: Bool
    let isLiked: Bool
    let isSaved: Bool
    let isFollowing: Bool
    let onToggleLike: () -> Void
    let onToggleSave: () -> Void
    let onToggleFollow: () -> Void
    let onOpenComments: () -> Void
    let onOpenGifts: () -> Void
    let onManageOwn: (() -> Void)?
    var onReportReel: ((String) -> Void)? = nil
    var onBlockCreator: (() -> Void)? = nil

    @State private var player: AVPlayer?
    @State private var loadedURLString = ""
    @State private var isPausedManually = false
    @State private var loopObserver: NSObjectProtocol?

    private var videoURLString: String {
        reel.string("video_url", fallback: reel.string("file_url", fallback: reel.string("media_url")))
    }

    private var thumbURLString: String {
        StaffReelMediaHelper.upgradeReelImageUrlToMaxQuality(
            reel.string("thumbnail_url", fallback: reel.string("thumb_url", fallback: reel.string("cover_url", fallback: reel.string("image")))),
            hdEnabled: isHdEnabled
        )
    }

    private var creatorName: String {
        reel.string("creator_name", fallback: reel.dict("user")?.string("name") ?? reel.dict("staff")?.string("name") ?? "Lipslay Specialist")
    }

    private var creatorAvatar: String {
        reel.string("creator_avatar", fallback: reel.dict("user")?.string("avatar") ?? reel.dict("staff")?.string("avatar") ?? "")
    }

    private var caption: String {
        reel.string("caption", fallback: reel.string("title", fallback: "Luxury Salon Transformation ✨"))
    }

    private var musicTrackTitle: String {
        reel.string("music_track", fallback: reel.string("audio_title"))
    }

    var body: some View {
        ZStack {
            Color.black

            if !thumbURLString.isEmpty, let tUrl = URL(string: thumbURLString) {
                AsyncImage(url: tUrl) { phase in
                    if case .success(let img) = phase {
                        img.resizable().scaledToFill()
                    } else {
                        Color.black
                    }
                }
            }

            if let activePlayer = player {
                StaffLoopingReelVideoLayer(player: activePlayer)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        isPausedManually.toggle()
                        if isPausedManually {
                            activePlayer.pause()
                        } else {
                            activePlayer.play()
                        }
                    }
            }

            if isPausedManually {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(.white.opacity(0.8))
                    .allowsHitTesting(false)
            }

            VStack {
                Spacer()
                LinearGradient(
                    colors: [.clear, .black.opacity(0.85)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 260)
            }
            .allowsHitTesting(false)

            VStack {
                Spacer()
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            StaffAvatarView(url: creatorAvatar, name: creatorName, size: 40)
                                .overlay(Circle().stroke(StaffTheme.gold, lineWidth: 1.5))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(creatorName)
                                    .font(.subheadline.weight(.heavy))
                                    .foregroundStyle(.white)
                                Text(reel.string("service_name", fallback: "Verified Lipslay Pro"))
                                    .font(.caption2)
                                    .foregroundStyle(StaffTheme.gold)
                            }
                            if onManageOwn == nil {
                                Button(action: onToggleFollow) {
                                    Text(isFollowing ? "Following" : "Follow")
                                        .font(.caption2.weight(.heavy))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(isFollowing ? Color.white.opacity(0.2) : StaffTheme.rose)
                                        .clipShape(Capsule())
                                }
                            }
                        }

                        Text(caption)
                            .font(.subheadline)
                            .foregroundStyle(.white)
                            .lineLimit(3)

                        if !reel.string("tags").isEmpty {
                            Text(reel.string("tags"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(StaffTheme.gold)
                                .lineLimit(1)
                        }

                        if !musicTrackTitle.isEmpty {
                            Label(musicTrackTitle, systemImage: "music.note")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                    }

                    Spacer()

                    VStack(spacing: 18) {
                        railButton(
                            icon: isLiked ? "heart.fill" : "heart",
                            label: "\(reel.int("likes_count", fallback: reel.int("likes")) + (isLiked && !reel.bool("is_liked") ? 1 : 0))",
                            tint: isLiked ? StaffTheme.rose : .white,
                            action: onToggleLike
                        )

                        railButton(
                            icon: "bubble.right.fill",
                            label: "\(reel.int("comments_count", fallback: reel.int("comments")))",
                            tint: .white,
                            action: onOpenComments
                        )

                        railButton(
                            icon: isSaved ? "bookmark.fill" : "bookmark",
                            label: "Save",
                            tint: isSaved ? StaffTheme.gold : .white,
                            action: onToggleSave
                        )

                        railButton(
                            icon: "sparkles",
                            label: "React",
                            tint: StaffTheme.gold,
                            action: onOpenGifts
                        )

                        ShareLink(item: "Watch \(creatorName) on Lipslay UAE: https://lipslay.ae/reels?reel=\(reel.int("id"))") {
                            VStack(spacing: 3) {
                                Image(systemName: "arrowshape.turn.up.right.fill")
                                    .font(.title3)
                                    .foregroundStyle(.white)
                                Text("Share")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        }

                        Button {
                            isMuted.toggle()
                            player?.isMuted = isMuted
                        } label: {
                            Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(Color.black.opacity(0.5))
                                .clipShape(Circle())
                        }

                        if let manage = onManageOwn {
                            Button(action: manage) {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(StaffTheme.gold)
                                    .frame(width: 34, height: 34)
                                    .background(Color.black.opacity(0.6))
                                    .clipShape(Circle())
                            }
                        } else {
                            Menu {
                                Menu("Report Content") {
                                    Button("Spam") { onReportReel?("Spam") }
                                    Button("Inappropriate Content") { onReportReel?("Inappropriate Content") }
                                    Button("Harassment or Abuse") { onReportReel?("Harassment or Abuse") }
                                }
                                Button(role: .destructive) {
                                    onBlockCreator?()
                                } label: {
                                    Label("Block Creator", systemImage: "hand.raised.fill")
                                }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 34, height: 34)
                                    .background(Color.black.opacity(0.6))
                                    .clipShape(Circle())
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 92)
            }
        }
        .onChange(of: isActive) { _, active in
            if active {
                Task { await prepareAndPlayIfNeeded() }
            } else {
                player?.pause()
            }
        }
        .onChange(of: isHdEnabled) { _, hd in
            player?.currentItem?.preferredPeakBitRate = hd ? 0 : 1_500_000
        }
        .onChange(of: videoURLString) { _, newUrl in
            guard newUrl != loadedURLString else { return }
            player?.pause()
            if let obs = loopObserver {
                NotificationCenter.default.removeObserver(obs)
                loopObserver = nil
            }
            player = nil
            loadedURLString = ""
            isPausedManually = false
            if isActive {
                Task { await prepareAndPlayIfNeeded() }
            }
        }
        .onChange(of: isMuted) { _, muted in
            player?.isMuted = muted
        }
        .task {
            if isActive {
                await prepareAndPlayIfNeeded()
            }
        }
        .onDisappear {
            player?.pause()
            if let obs = loopObserver {
                NotificationCenter.default.removeObserver(obs)
                loopObserver = nil
            }
        }
    }

    private func railButton(icon: String, label: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(tint)
                Text(label)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
    }

    private func prepareAndPlayIfNeeded() async {
        let rawVid = videoURLString
        guard !rawVid.isEmpty, StaffReelMediaHelper.isReelVideoMedia(rawVid, mediaType: reel.string("media_type", fallback: "video")) else {
            return
        }
        if let existing = player, loadedURLString == rawVid {
            existing.isMuted = isMuted
            existing.currentItem?.preferredPeakBitRate = isHdEnabled ? 0 : 1_500_000
            if isActive && !isPausedManually { existing.play() }
            return
        }
        if player != nil {
            await MainActor.run {
                player?.pause()
                if let obs = loopObserver {
                    NotificationCenter.default.removeObserver(obs)
                    loopObserver = nil
                }
                player = nil
                loadedURLString = ""
            }
        }
        guard let playURL = await StaffVideoCacheManager.shared.resolvePlaybackURL(for: rawVid) else { return }
        await MainActor.run {
            guard videoURLString == rawVid else { return }
            if let obs = loopObserver {
                NotificationCenter.default.removeObserver(obs)
                loopObserver = nil
            }
            let item = AVPlayerItem(url: playURL)
            item.preferredPeakBitRate = isHdEnabled ? 0 : 1_500_000
            let av = AVPlayer(playerItem: item)
            av.automaticallyWaitsToMinimizeStalling = true
            av.isMuted = isMuted
            loopObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { _ in
                av.seek(to: .zero)
                av.play()
            }
            loadedURLString = rawVid
            player = av
            if isActive && !isPausedManually {
                av.play()
            }
        }
    }
}

// MARK: - Publish Reel Sheet (720p MP4 Transcode + Salon Music Library + Content Safety + Legal Policy Gate)

struct StaffUploadReelSheet: View {
    @Environment(\.dismiss) private var dismiss
    var onUploaded: () -> Void

    @State private var title = ""
    @State private var caption = ""
    @State private var tags = "#lipslay #dubaisalon #transformation"
    @State private var selectedServiceId: String = ""
    @State private var catalogServices: [[String: Any]] = []
    @State private var visibility = "public"
    @State private var selectedMusicTrack: StaffSalonMusicTrack?
    @State private var showMusicPicker = false
    @State private var showLegalGate = false

    @State private var selectedItem: PhotosPickerItem?
    @State private var selectedCoverItem: PhotosPickerItem?
    @State private var mediaData: Data?
    @State private var thumbData: Data?
    @State private var mediaMimeType: String = "video/mp4"
    @State private var mediaFileName: String = "reel.mp4"
    @State private var showCameraStudio = false
    @State private var isTranscoding = false
    @State private var isSaving = false
    @State private var errorMsg: String?

    init(onUploaded: @escaping () -> Void) {
        self.onUploaded = onUploaded
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Capture or Select 720p MP4 Reel Media") {
                    Button {
                        showCameraStudio = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "camera.aperture")
                                .font(.title3)
                                .foregroundStyle(StaffTheme.gold)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Record in 0.5x–3x Pro Camera Studio")
                                    .font(.subheadline.weight(.bold))
                                Text("Hardware H.264 720p MP4 + Beauty Ring-Light")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    PhotosPicker(selection: $selectedItem, matching: .any(of: [.videos, .images])) {
                        HStack {
                            Image(systemName: mediaData == nil ? "video.badge.plus" : "checkmark.seal.fill")
                                .foregroundStyle(mediaData == nil ? StaffTheme.rose : StaffTheme.emerald)
                            Text(isTranscoding
                                 ? "Transcoding to 720p MP4..."
                                 : (mediaData == nil ? "Choose Video or Photo from Library" : "Media Ready (\(mediaData!.count / 1024) KB)"))
                                .fontWeight(.semibold)
                        }
                    }
                    .onChange(of: selectedItem) { _, newItem in
                        guard let newItem else { return }
                        Task {
                            await transcodeOrLoadPickedItem(newItem)
                        }
                    }

                    PhotosPicker(selection: $selectedCoverItem, matching: .images) {
                        HStack {
                            Image(systemName: "photo.artframe")
                                .foregroundStyle(StaffTheme.gold)
                            Text(thumbData == nil ? "Optional Custom Cover Thumbnail" : "Cover Thumbnail Ready ✓")
                                .font(.caption.weight(.semibold))
                        }
                    }
                    .onChange(of: selectedCoverItem) { _, item in
                        guard let item else { return }
                        Task {
                            if let d = try? await item.loadTransferable(type: Data.self) {
                                thumbData = d
                            }
                        }
                    }

                    Button {
                        showMusicPicker = true
                    } label: {
                        HStack {
                            Image(systemName: "music.quarternote.3")
                                .foregroundStyle(StaffTheme.gold)
                            Text(selectedMusicTrack == nil ? "Add Salon Music Track" : "🎵 \(selectedMusicTrack!.title)")
                                .font(.caption.weight(.bold))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("Reel Details & Bookable Service Link") {
                    TextField("Reel Title (e.g. Bridal Balayage & Glow)", text: $title)
                    TextField("Caption (describe the transformation ✨)", text: $caption, axis: .vertical)
                        .lineLimit(2...4)
                    TextField("Hashtags (e.g. #bridal #balayage #dubai)", text: $tags)

                    if !catalogServices.isEmpty {
                        Picker("Link Bookable Service", selection: $selectedServiceId) {
                            Text("None (General Portfolio)").tag("")
                            ForEach(Array(catalogServices.enumerated()), id: \.offset) { _, svc in
                                let sid = "\(svc.int("id"))"
                                Text("\(svc.string("name")) (AED \(svc.string("price", fallback: "0")))").tag(sid)
                            }
                        }
                    }

                    Picker("Visibility", selection: $visibility) {
                        Text("Public UAE Discovery Feed").tag("public")
                        Text("Storefront Portfolio Only").tag("portfolio")
                        Text("Save as Draft").tag("draft")
                    }
                }

                if let err = errorMsg {
                    Section {
                        Text(err).font(.caption.weight(.bold)).foregroundStyle(.red)
                    }
                }

                Section {
                    Button {
                        if StaffSessionStore.shared.legalAccepted {
                            submitReel(isDraft: visibility == "draft")
                        } else {
                            Task {
                                let accepted = await StaffLegalPolicyService.resolveAccepted()
                                if accepted {
                                    submitReel(isDraft: visibility == "draft")
                                } else {
                                    showLegalGate = true
                                }
                            }
                        }
                    } label: {
                        HStack {
                            Spacer()
                            if isSaving {
                                ProgressView().padding(.trailing, 6)
                            }
                            Text(isSaving ? "Uploading Reel..." : "Publish Reel Now")
                                .fontWeight(.bold)
                            Spacer()
                        }
                    }
                    .disabled((caption.isEmpty && title.isEmpty) || isSaving || isTranscoding)
                }
            }
            .navigationTitle("Publish Reel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
            .fullScreenCover(isPresented: $showCameraStudio) {
                StaffCameraStudioSheet(title: "0.5x–3x Reel Studio", mode: .photoAndVideo) { captured in
                    mediaData = captured.data
                    mediaMimeType = captured.mimeType
                    mediaFileName = captured.fileName
                    thumbData = captured.thumbnailData
                }
            }
            .sheet(isPresented: $showMusicPicker) {
                StaffMusicLibraryPickerSheet(selectedTrack: $selectedMusicTrack)
            }
            .sheet(isPresented: $showLegalGate) {
                StaffReelsCreatorPolicyGateSheet {
                    submitReel(isDraft: visibility == "draft")
                }
            }
            .task {
                if let res = try? await StaffAPIClient.shared.get("staff/catalog-services") {
                    let all = (res.dictArray("services").isEmpty ? res.dictArray("data") : res.dictArray("services"))
                        .filter { StaffBeautyCatalog.isBeautyService($0) }
                    catalogServices = all.filter { $0.bool("assigned") || $0.bool("selected") || $0.bool("is_attached") || $0.bool("enabled") }
                    if catalogServices.isEmpty { catalogServices = Array(all.prefix(20)) }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func transcodeOrLoadPickedItem(_ newItem: PhotosPickerItem) async {
        isTranscoding = true
        defer { isTranscoding = false }
        guard let data = try? await newItem.loadTransferable(type: Data.self), !data.isEmpty else { return }
        let isVid = newItem.supportedContentTypes.contains { $0.conforms(to: .movie) || $0.conforms(to: .video) }
        let ts = Int(Date().timeIntervalSince1970)
        if isVid {
            let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("reel_pick_raw_\(ts).mov")
            try? data.write(to: tmp, options: .atomic)
            defer { try? FileManager.default.removeItem(at: tmp) }
            do {
                let transcoded = try await StaffVideoTranscoder.transcodeTo720pMP4(sourceURL: tmp)
                mediaData = transcoded.data
                mediaMimeType = "video/mp4"
                mediaFileName = transcoded.mp4URL.lastPathComponent
                thumbData = transcoded.thumbnailData
            } catch {
                errorMsg = error.localizedDescription
            }
        } else {
            mediaData = data
            mediaMimeType = "image/jpeg"
            mediaFileName = "reel_\(ts).jpg"
            thumbData = data
        }
    }

    private func submitReel(isDraft: Bool) {
        if mediaData == nil && !isDraft {
            errorMsg = "Please record or select a video or photo before publishing."
            return
        }
        let finalTitle = title.trimmingCharacters(in: .whitespaces).isEmpty ? caption : title
        let finalCaption = caption.trimmingCharacters(in: .whitespaces).isEmpty ? finalTitle : caption

        if let violation = StaffContentSafetyFilter.validatePublicText(finalTitle + " " + finalCaption + " " + tags) {
            errorMsg = violation
            return
        }

        errorMsg = nil
        isSaving = true

        Task {
            var fields: [String: String] = [
                "title": finalTitle,
                "caption": finalCaption,
                "tags": tags,
                "visibility": isDraft ? "draft" : visibility,
                "action": isDraft ? "draft" : "publish"
            ]
            if !selectedServiceId.isEmpty {
                fields["service_id"] = selectedServiceId
            }
            if let track = selectedMusicTrack {
                fields["music_track"] = track.title
                fields["audio_track_id"] = track.id
            }

            do {
                if let data = mediaData {
                    var files: [StaffMultipartFile] = [
                        StaffMultipartFile(field: "file", fileName: mediaFileName, mimeType: mediaMimeType, data: data)
                    ]
                    if let thumb = thumbData {
                        files.append(StaffMultipartFile(field: "thumb", fileName: "thumb_\(Int(Date().timeIntervalSince1970)).jpg", mimeType: "image/jpeg", data: thumb))
                    }
                    do {
                        _ = try await StaffAPIClient.shared.uploadMultipartFiles("reels", fields: fields, files: files)
                    } catch {
                        _ = try await StaffAPIClient.shared.uploadMultipart(
                            "staff/reels",
                            fields: fields,
                            fileField: "video",
                            fileName: mediaFileName,
                            mimeType: mediaMimeType,
                            fileData: data
                        )
                    }
                } else {
                    _ = try await StaffAPIClient.shared.post("staff/reels", body: fields)
                }

                await MainActor.run {
                    isSaving = false
                    onUploaded()
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    isSaving = false
                    errorMsg = (error as? StaffApiError)?.message ?? error.localizedDescription
                }
            }
        }
    }
}

// MARK: - Complimentary Creator Appreciation & Read-Only Earned Balance Sheet (`3.1.1` Compliant)

struct StaffCreatorGiftsExchangeSheet: View {
    @Environment(\.dismiss) private var dismiss
    var targetReelId: Int = 0

    @State private var tab = "Send" // "Send" or "Received"
    @State private var gifts: [[String: Any]] = []
    @State private var earnedBalanceAED: Double = 0.0
    @State private var isLoading = true
    @State private var sendingGiftCode: String?
    @State private var banner: String?
    @State private var bannerIsError = false

    private let complimentaryReactions: [(code: String, icon: String, name: String, subtitle: String)] = [
        ("velvet_rose", "🌹", "Velvet Salon Rose", "Complimentary Appreciation"),
        ("gold_tiara", "✨", "Gold Glam Sparkle", "Complimentary Appreciation"),
        ("dubai_diamond", "💎", "Dubai Diamond Applause", "Complimentary Appreciation"),
        ("bridal_crown", "👑", "Royal Bridal Crown", "Complimentary Appreciation")
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    ForEach(["Send", "Received"], id: \.self) { t in
                        let active = tab == t
                        Button {
                            tab = t
                        } label: {
                            Text(t == "Send" ? "✨ Send Appreciation" : "🏅 Earned Summary")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(active ? .black : .white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(active ? StaffTheme.gold : StaffTheme.surface)
                                .clipShape(Capsule())
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)

                if let msg = banner {
                    Text(msg)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(bannerIsError ? .white : .black)
                        .frame(maxWidth: .infinity)
                        .padding(10)
                        .background(bannerIsError ? StaffPalette.danger : StaffTheme.gold)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .padding(.horizontal, 16)
                }

                if tab == "Send" {
                    ScrollView {
                        VStack(spacing: 12) {
                            HStack(spacing: 8) {
                                Image(systemName: "heart.circle.fill")
                                    .foregroundStyle(StaffTheme.emerald)
                                Text("Complimentary creator appreciation reactions — free to send to fellow specialists.")
                                    .font(.caption2)
                                    .foregroundStyle(StaffTheme.textMuted)
                                Spacer()
                            }
                            .padding(11)
                            .background(StaffTheme.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 12))

                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                                ForEach(complimentaryReactions, id: \.code) { item in
                                    VStack(spacing: 8) {
                                        Text(item.icon)
                                            .font(.system(size: 38))
                                        Text(item.name)
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.white)
                                            .multilineTextAlignment(.center)
                                        Text("Complimentary")
                                            .font(.caption2.weight(.heavy))
                                            .foregroundStyle(StaffTheme.emerald)
                                        Button {
                                            Task { await sendComplimentaryReaction(item) }
                                        } label: {
                                            Text(sendingGiftCode == item.code ? "Sending..." : "Send Reaction")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(.white)
                                                .frame(maxWidth: .infinity)
                                                .padding(.vertical, 8)
                                                .background(StaffTheme.rose)
                                                .clipShape(Capsule())
                                        }
                                        .disabled(sendingGiftCode != nil)
                                    }
                                    .padding(14)
                                    .background(StaffTheme.surface)
                                    .clipShape(RoundedRectangle(cornerRadius: 16))
                                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))
                                }
                            }
                        }
                        .padding(16)
                    }
                } else if isLoading {
                    Spacer()
                    ProgressView().tint(StaffTheme.gold)
                    Spacer()
                } else {
                    VStack(spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("CREATOR EARNED BALANCE (READ-ONLY)")
                                    .font(.system(size: 9.5, weight: .heavy))
                                    .tracking(1)
                                    .foregroundStyle(StaffTheme.gold)
                                Text(String(format: "AED %.2f", earnedBalanceAED))
                                    .font(.title2.weight(.black))
                                    .foregroundStyle(.white)
                                Text("Eligible for standard UAE Bank IBAN payout via Wallet")
                                    .font(.caption2)
                                    .foregroundStyle(StaffTheme.textMuted)
                            }
                            Spacer()
                            Text("PAYOUT ELIGIBLE")
                                .font(.system(size: 9, weight: .black))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(StaffTheme.emerald)
                                .clipShape(Capsule())
                        }
                        .padding(14)
                        .background(StaffTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.gold.opacity(0.4), lineWidth: 1))
                        .padding(.horizontal, 16)

                        if gifts.isEmpty {
                            Spacer()
                            VStack(spacing: 10) {
                                Image(systemName: "sparkles.rectangle.stack.fill")
                                    .font(.system(size: 46))
                                    .foregroundStyle(StaffTheme.gold)
                                Text("No Creator Appreciation Yet")
                                    .font(.headline)
                                    .foregroundStyle(.white)
                                Text("Complimentary appreciation reactions and payout-eligible creator earnings from your Reels appear here.")
                                    .font(.caption)
                                    .foregroundStyle(StaffTheme.textMuted)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 36)
                            }
                            Spacer()
                        } else {
                            List {
                                ForEach(Array(gifts.enumerated()), id: \.offset) { _, g in
                                    let val = g.double("aed_value", fallback: g.double("amount"))
                                    HStack(spacing: 12) {
                                        Text(g.string("icon", fallback: "✨"))
                                            .font(.title2)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(g.string("gift_name", fallback: g.string("title", fallback: "Creator Appreciation")))
                                                .font(.subheadline.weight(.bold))
                                                .foregroundStyle(.white)
                                            Text(val > 0
                                                 ? "From \(g.string("sender_name", fallback: "Client")) • AED \(String(format: "%.2f", val))"
                                                 : "From \(g.string("sender_name", fallback: "Community")) • Complimentary")
                                                .font(.caption2)
                                                .foregroundStyle(StaffTheme.gold)
                                        }
                                        Spacer()
                                        Text(g.string("status", fallback: "Recorded").capitalized)
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(StaffTheme.emerald)
                                    }
                                    .listRowBackground(StaffTheme.surface)
                                }
                            }
                            .listStyle(.plain)
                            .scrollContentBackground(.hidden)
                        }
                    }
                }
            }
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationTitle("Creator Appreciation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                tab = targetReelId > 0 ? "Send" : "Received"
            }
            .task {
                await loadGifts()
            }
        }
        .preferredColorScheme(.dark)
    }

    private func sendComplimentaryReaction(_ item: (code: String, icon: String, name: String, subtitle: String)) async {
        sendingGiftCode = item.code
        bannerIsError = false
        defer { sendingGiftCode = nil }
        let payload: [String: Any] = [
            "gift_code": item.code,
            "gift_name": item.name,
            "reaction": item.code,
            "amount": 0,
            "is_complimentary": true,
            "reel_id": targetReelId
        ]
        if targetReelId > 0 {
            if let _ = try? await StaffAPIClient.shared.post("discover/reels/\(targetReelId)/gift", body: payload) {
                bannerIsError = false
                banner = "Sent complimentary \(item.icon) \(item.name)!"
                return
            }
        }
        do {
            _ = try await StaffAPIClient.shared.post("discover/gifts/send", body: payload)
            bannerIsError = false
            banner = "Sent complimentary \(item.icon) \(item.name)!"
        } catch {
            bannerIsError = true
            banner = (error as? StaffApiError)?.message ?? "Could not send \(item.name). Please try again."
        }
    }

    private func loadGifts() async {
        isLoading = true
        if let res = try? await StaffAPIClient.shared.get("discover/gifts/history") {
            let d = res.dict("data") ?? res
            gifts = res.dictArray("gifts").isEmpty ? res.dictArray("data") : res.dictArray("gifts")
            let apiEarned = d.double("earned_balance_aed", fallback: d.double("total_earned_aed", fallback: -1))
            if apiEarned >= 0 {
                earnedBalanceAED = apiEarned
            } else {
                earnedBalanceAED = gifts.reduce(0.0) { $0 + $1.double("aed_value", fallback: $1.double("amount")) }
            }
        }
        isLoading = false
    }
}

// MARK: - Live Camera Stage Sheet (`StaffLiveBroadcastStageSheet` + 4-Seat Co-Host Grid + PK Battle Mode)

enum StaffLiveStageMode: String, CaseIterable, Identifiable {
    case solo = "solo"
    case coHostGrid = "cohost_grid"
    case pkBattle = "pk_battle"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .solo: return "Solo"
        case .coHostGrid: return "4-Seat Grid"
        case .pkBattle: return "PK Battle"
        }
    }

    var icon: String {
        switch self {
        case .solo: return "person.fill"
        case .coHostGrid: return "square.grid.2x2.fill"
        case .pkBattle: return "bolt.horizontal.circle.fill"
        }
    }
}

struct StaffLiveCoHostSeat: Identifiable {
    let id: Int // 1..4
    var guestName: String
    var isHost: Bool
    var isOccupied: Bool
    var isMuted: Bool
    var isSpeaking: Bool
}

struct StaffLiveStageChatItem: Identifiable {
    let id: String
    let sender: String
    let text: String
    let isSystem: Bool
}

final class StaffLiveBroadcastStageController: NSObject, ObservableObject {
    let session = AVCaptureSession()

    @Published var isSessionRunning = false
    @Published var cameraUnavailable = false
    @Published var isFrontCamera = true
    @Published var isMicMuted = false
    @Published var isOnAir = false
    @Published var isStartingLive = false
    @Published var liveSeconds = 0
    @Published var statusMessage = "Stage Standby — Preview Ready"
    @Published var errorMessage: String?
    @Published var liveSessionSlug: String = ""
    @Published var liveSessionId: Int = 0
    @Published var stageMode: StaffLiveStageMode = .solo

    // 4-Seat Co-Host Grid (Seat 1 = Host, Seats 2..4 = Guests)
    @Published var coHostSeats: [StaffLiveCoHostSeat] = [
        StaffLiveCoHostSeat(id: 1, guestName: "You (Host)", isHost: true, isOccupied: true, isMuted: false, isSpeaking: true),
        StaffLiveCoHostSeat(id: 2, guestName: "", isHost: false, isOccupied: false, isMuted: false, isSpeaking: false),
        StaffLiveCoHostSeat(id: 3, guestName: "", isHost: false, isOccupied: false, isMuted: false, isSpeaking: false),
        StaffLiveCoHostSeat(id: 4, guestName: "", isHost: false, isOccupied: false, isMuted: false, isSpeaking: false)
    ]

    // PK Battle Mode (5-minute = 300s countdown)
    @Published var isPkActive = false
    @Published var isPkLoading = false
    @Published var pkRemainingSeconds = 300
    @Published var pkHostScore = 0
    @Published var pkOpponentScore = 0
    @Published var pkOpponentName = "Challenger Salon"
    @Published var pkRelayToken: String = ""

    // Live Viewer Chat Overlay
    @Published var viewerChatItems: [StaffLiveStageChatItem] = [
        StaffLiveStageChatItem(id: "welcome", sender: "Lipslay Stage", text: "Go Live to interact with viewers, invite up to 3 co-hosts, or launch a 5-min PK Battle.", isSystem: true)
    ]
    @Published var viewerLikesCount = 0

    private let sessionQueue = DispatchQueue(label: "com.lipslay.staff.livestage.queue")
    private var videoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var liveTimer: Timer?
    private var pkTimer: Timer?

    func startPreview() {
        let camStatus = AVCaptureDevice.authorizationStatus(for: .video)
        if camStatus == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                if granted {
                    AVCaptureDevice.requestAccess(for: .audio) { _ in
                        self?.configureSession()
                    }
                } else {
                    DispatchQueue.main.async {
                        self?.cameraUnavailable = true
                        self?.statusMessage = "Camera permission required for Live Stage."
                    }
                }
            }
        } else if camStatus == .authorized {
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                    self?.configureSession()
                }
            } else {
                configureSession()
            }
        } else {
            DispatchQueue.main.async {
                self.cameraUnavailable = true
                self.statusMessage = "Simulator or restricted camera hardware detected."
            }
        }
    }

    func stopSession() {
        liveTimer?.invalidate()
        liveTimer = nil
        pkTimer?.invalidate()
        pkTimer = nil
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            DispatchQueue.main.async {
                self.isSessionRunning = false
                self.isOnAir = false
                self.isPkActive = false
            }
        }
    }

    func flipCamera() {
        isFrontCamera.toggle()
        configureSession()
    }

    func toggleMicMute() {
        isMicMuted.toggle()
        let muted = isMicMuted
        if !coHostSeats.isEmpty {
            coHostSeats[0].isMuted = muted
        }
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            if muted {
                if let aIn = self.audioInput {
                    self.session.removeInput(aIn)
                }
            } else {
                if let aIn = self.audioInput, self.session.canAddInput(aIn) {
                    self.session.addInput(aIn)
                } else if let mic = AVCaptureDevice.default(for: .audio),
                          let newMic = try? AVCaptureDeviceInput(device: mic),
                          self.session.canAddInput(newMic) {
                    self.session.addInput(newMic)
                    self.audioInput = newMic
                }
            }
            self.session.commitConfiguration()
        }
    }

    @MainActor
    func toggleLiveSession(title: String) async {
        errorMessage = nil
        if isOnAir {
            liveTimer?.invalidate()
            liveTimer = nil
            pkTimer?.invalidate()
            pkTimer = nil
            isOnAir = false
            isPkActive = false
            statusMessage = "Stage Ended • Preview Ready"
            let slugToEnd = liveSessionSlug
            if !slugToEnd.isEmpty {
                _ = try? await StaffAPIClient.shared.post("v1/universal/partner-network/live-studio/watch/\(slugToEnd)/interact", body: [
                    "type": "end_session",
                    "action": "end"
                ])
            }
            return
        }

        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Salon Live Showcase"
            : title.trimmingCharacters(in: .whitespacesAndNewlines)

        isStartingLive = true
        defer { isStartingLive = false }

        let payload: [String: Any] = [
            "title": cleanTitle,
            "source": "ios_staff",
            "mode": stageMode.rawValue,
            "cohost_enabled": stageMode == .coHostGrid,
            "pk_enabled": stageMode == .pkBattle
        ]

        do {
            let res: [String: Any]
            do {
                res = try await StaffAPIClient.shared.post("v1/universal/partner-network/live-studio/sessions", body: payload)
            } catch let err as StaffApiError where err.code == 404 || err.code == 405 {
                res = try await StaffAPIClient.shared.post("v1/universal/partner-network/live-studio/start", body: payload)
            }

            let root = res.dict("session") ?? res.dict("data") ?? res
            let sid = root.int("id", fallback: res.int("session_id"))
            let slug = root.string("slug", fallback: res.string("slug", fallback: sid > 0 ? "session-\(sid)" : "staff-\(StaffSessionStore.shared.userId)"))

            liveSessionId = sid
            liveSessionSlug = slug
            liveSeconds = 0
            isOnAir = true
            statusMessage = "ON AIR • \(cleanTitle)"
            viewerChatItems.append(StaffLiveStageChatItem(
                id: "live_\(Int(Date().timeIntervalSince1970))",
                sender: "Lipslay Stage",
                text: "Broadcast is live! Room slug: \(slug)",
                isSystem: true
            ))

            liveTimer?.invalidate()
            liveTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.liveSeconds += 1
                }
            }
        } catch {
            // Do NOT flip ON AIR on failure — surface real API error!
            isOnAir = false
            let msg = (error as? StaffApiError)?.message ?? error.localizedDescription
            errorMessage = msg
            statusMessage = "Go Live failed: \(msg)"
        }
    }

    @MainActor
    func inviteCoHost(seatId: Int, name: String) async {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let idx = coHostSeats.firstIndex(where: { $0.id == seatId && !$0.isHost }) else { return }
        coHostSeats[idx].guestName = clean
        coHostSeats[idx].isOccupied = true
        coHostSeats[idx].isMuted = false
        coHostSeats[idx].isSpeaking = true
        viewerChatItems.append(StaffLiveStageChatItem(
            id: "cohost_join_\(seatId)_\(Int(Date().timeIntervalSince1970))",
            sender: "Stage Host",
            text: "Invited \(clean) to Co-Host Seat #\(seatId).",
            isSystem: true
        ))
        if isOnAir && !liveSessionSlug.isEmpty {
            _ = try? await StaffAPIClient.shared.post("v1/universal/partner-network/live-studio/watch/\(liveSessionSlug)/interact", body: [
                "type": "cohost_invite",
                "seat": seatId,
                "guest_name": clean
            ])
        }
    }

    @MainActor
    func toggleSeatMute(seatId: Int) {
        if seatId == 1 {
            toggleMicMute()
            return
        }
        guard let idx = coHostSeats.firstIndex(where: { $0.id == seatId }) else { return }
        coHostSeats[idx].isMuted.toggle()
        coHostSeats[idx].isSpeaking = !coHostSeats[idx].isMuted
    }

    @MainActor
    func kickCoHost(seatId: Int) {
        guard let idx = coHostSeats.firstIndex(where: { $0.id == seatId && !$0.isHost }) else { return }
        let oldName = coHostSeats[idx].guestName
        coHostSeats[idx].guestName = ""
        coHostSeats[idx].isOccupied = false
        coHostSeats[idx].isMuted = false
        coHostSeats[idx].isSpeaking = false
        if !oldName.isEmpty {
            viewerChatItems.append(StaffLiveStageChatItem(
                id: "cohost_kick_\(seatId)_\(Int(Date().timeIntervalSince1970))",
                sender: "Stage Host",
                text: "Removed \(oldName) from Seat #\(seatId).",
                isSystem: true
            ))
        }
    }

    @MainActor
    func startOrResetPkBattle(opponent: String) async {
        errorMessage = nil
        if isPkActive {
            pkTimer?.invalidate()
            pkTimer = nil
            isPkActive = false
            pkRemainingSeconds = 300
            statusMessage = isOnAir ? "ON AIR • PK Battle Ended" : "PK Battle Stopped"
            return
        }

        let cleanOpponent = opponent.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanOpponent.isEmpty { pkOpponentName = cleanOpponent }

        guard isOnAir, !liveSessionSlug.isEmpty else {
            errorMessage = "Tap 'Go Live on Stage' first to launch a live PK Battle relay."
            return
        }

        isPkLoading = true
        defer { isPkLoading = false }

        do {
            let res = try await StaffAPIClient.shared.post(
                "v1/universal/partner-network/live-studio/watch/\(liveSessionSlug)/pk-relay-token",
                body: [
                    "opponent_name": pkOpponentName,
                    "duration_seconds": 300
                ]
            )
            let data = res.dict("data") ?? res
            pkRelayToken = data.string("token", fallback: data.string("relay_token", fallback: res.string("token")))
            let srvHostScore = data.int("host_score", fallback: 0)
            let srvOppScore = data.int("opponent_score", fallback: 0)
            pkHostScore = srvHostScore
            pkOpponentScore = srvOppScore
            pkRemainingSeconds = 300
            isPkActive = true
            stageMode = .pkBattle
            statusMessage = "PK BATTLE LIVE • 5:00 Timer"
            viewerChatItems.append(StaffLiveStageChatItem(
                id: "pk_start_\(Int(Date().timeIntervalSince1970))",
                sender: "PK Arena",
                text: "5-Minute PK Battle started vs \(pkOpponentName)!",
                isSystem: true
            ))

            pkTimer?.invalidate()
            pkTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if self.pkRemainingSeconds > 0 {
                        self.pkRemainingSeconds -= 1
                    } else {
                        self.pkTimer?.invalidate()
                        self.pkTimer = nil
                        self.isPkActive = false
                        self.statusMessage = "PK Battle Complete!"
                    }
                }
            }
        } catch {
            let msg = (error as? StaffApiError)?.message ?? error.localizedDescription
            errorMessage = "PK Relay failed: \(msg)"
        }
    }

    @MainActor
    func sendViewerInteraction(type: String, message: String = "") async {
        errorMessage = nil
        let cleanMsg = message.trimmingCharacters(in: .whitespacesAndNewlines)
        if type == "comment" && cleanMsg.isEmpty { return }

        guard isOnAir, !liveSessionSlug.isEmpty else {
            errorMessage = "Go Live on Stage first to send viewer interactions."
            return
        }

        var body: [String: Any] = ["type": type]
        if !cleanMsg.isEmpty {
            body["message"] = cleanMsg
            body["comment"] = cleanMsg
        }

        do {
            _ = try await StaffAPIClient.shared.post(
                "v1/universal/partner-network/live-studio/watch/\(liveSessionSlug)/interact",
                body: body
            )
            if type == "like" {
                viewerLikesCount += 1
                if stageMode == .pkBattle && isPkActive {
                    pkHostScore += 1
                }
            } else if !cleanMsg.isEmpty {
                viewerChatItems.append(StaffLiveStageChatItem(
                    id: "chat_\(Int(Date().timeIntervalSince1970))_\(viewerChatItems.count)",
                    sender: StaffSessionStore.shared.name.isEmpty ? "Host" : StaffSessionStore.shared.name,
                    text: cleanMsg,
                    isSystem: false
                ))
            }
        } catch {
            errorMessage = (error as? StaffApiError)?.message ?? "Could not send stage interaction."
        }
    }

    private func configureSession() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            self.session.sessionPreset = .high

            for input in self.session.inputs {
                self.session.removeInput(input)
            }

            let pos: AVCaptureDevice.Position = self.isFrontCamera ? .front : .back
            guard let camDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: pos),
                  let camIn = try? AVCaptureDeviceInput(device: camDevice),
                  self.session.canAddInput(camIn) else {
                self.session.commitConfiguration()
                DispatchQueue.main.async {
                    self.cameraUnavailable = true
                    self.statusMessage = "Camera preview unavailable (Simulator Fallback Active)."
                }
                return
            }

            self.session.addInput(camIn)
            self.videoInput = camIn

            if !self.isMicMuted,
               let mic = AVCaptureDevice.default(for: .audio),
               let micIn = try? AVCaptureDeviceInput(device: mic),
               self.session.canAddInput(micIn) {
                self.session.addInput(micIn)
                self.audioInput = micIn
            }

            self.session.commitConfiguration()
            if !self.session.isRunning {
                self.session.startRunning()
            }
            DispatchQueue.main.async {
                self.cameraUnavailable = false
                self.isSessionRunning = self.session.isRunning
            }
        }
    }
}

struct StaffLiveBroadcastStageSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var controller = StaffLiveBroadcastStageController()
    @State private var stageTitle: String = "Live Salon Transformation & Q&A ✨"
    @State private var liveChatInput: String = ""
    @State private var inviteSeatTarget: Int?
    @State private var inviteGuestName: String = ""
    @State private var pkRivalInput: String = "Dubai Glam Studio"

    private var formattedDuration: String {
        String(format: "%02d:%02d", controller.liveSeconds / 60, controller.liveSeconds % 60)
    }

    private var formattedPkTimer: String {
        String(format: "%02d:%02d", controller.pkRemainingSeconds / 60, controller.pkRemainingSeconds % 60)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // Base Camera / Mode Stage Canvas
            if controller.stageMode == .coHostGrid {
                coHostFourSeatGridCanvas
                    .padding(.top, 96)
                    .padding(.bottom, 250)
                    .padding(.horizontal, 12)
            } else if controller.stageMode == .pkBattle {
                pkBattleSplitCanvas
                    .padding(.top, 96)
                    .padding(.bottom, 250)
                    .padding(.horizontal, 10)
            } else {
                soloCameraCanvas
            }

            VStack(spacing: 0) {
                // Top Bar + Mode Switcher
                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        Button {
                            controller.stopSession()
                            dismiss()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 38, height: 38)
                                .background(Color.black.opacity(0.6))
                                .clipShape(Circle())
                        }

                        HStack(spacing: 6) {
                            Circle()
                                .fill(controller.isOnAir ? Color.red : StaffTheme.gold)
                                .frame(width: 8, height: 8)
                            Text(controller.isOnAir ? "ON AIR • \(formattedDuration)" : "STAGE STANDBY")
                                .font(.caption2.monospacedDigit().weight(.black))
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.black.opacity(0.62))
                        .clipShape(Capsule())

                        Spacer()

                        Button {
                            controller.toggleMicMute()
                        } label: {
                            Image(systemName: controller.isMicMuted ? "mic.slash.fill" : "mic.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(controller.isMicMuted ? StaffPalette.danger : .white)
                                .frame(width: 38, height: 38)
                                .background(Color.black.opacity(0.6))
                                .clipShape(Circle())
                        }

                        Button {
                            controller.flipCamera()
                        } label: {
                            Image(systemName: "camera.rotate.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 38, height: 38)
                                .background(Color.black.opacity(0.6))
                                .clipShape(Circle())
                        }
                    }

                    // Mode Switcher Pills: Solo | 4-Seat Grid | PK Battle
                    HStack(spacing: 8) {
                        ForEach(StaffLiveStageMode.allCases) { mode in
                            let active = controller.stageMode == mode
                            Button {
                                withAnimation(.spring(response: 0.25)) {
                                    controller.stageMode = mode
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: mode.icon)
                                        .font(.caption2)
                                    Text(mode.label)
                                        .font(.caption2.weight(.bold))
                                }
                                .foregroundStyle(active ? .black : .white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(active ? StaffTheme.gold : Color.black.opacity(0.55))
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(Color.white.opacity(active ? 0 : 0.22), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                        if controller.viewerLikesCount > 0 {
                            Label("\(controller.viewerLikesCount)", systemImage: "heart.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(StaffTheme.rose)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.black.opacity(0.6))
                                .clipShape(Capsule())
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)

                if let err = controller.errorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.white)
                        Text(err)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        Spacer()
                        Button {
                            controller.errorMessage = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.white.opacity(0.8))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(StaffPalette.danger.opacity(0.92))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                }

                Spacer()

                // Live Viewer Chat Overlay + Stage Controls
                VStack(spacing: 10) {
                    // Viewer Chat Feed
                    ScrollView {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(controller.viewerChatItems.suffix(6)) { item in
                                HStack(alignment: .top, spacing: 6) {
                                    Text(item.sender)
                                        .font(.caption2.weight(.heavy))
                                        .foregroundStyle(item.isSystem ? StaffTheme.gold : StaffTheme.rose)
                                    Text(item.text)
                                        .font(.caption2)
                                        .foregroundStyle(.white)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.black.opacity(0.55))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 95)

                    // Viewer Chat Input + Like Heart
                    HStack(spacing: 8) {
                        TextField("Reply to live viewers...", text: $liveChatInput)
                            .font(.caption)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(Color.black.opacity(0.65))
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(Color.white.opacity(0.22), lineWidth: 1))

                        Button {
                            let msg = liveChatInput
                            liveChatInput = ""
                            Task { await controller.sendViewerInteraction(type: "comment", message: msg) }
                        } label: {
                            Image(systemName: "paperplane.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.black)
                                .frame(width: 34, height: 34)
                                .background(StaffTheme.gold)
                                .clipShape(Circle())
                        }

                        Button {
                            Task { await controller.sendViewerInteraction(type: "like") }
                        } label: {
                            Image(systemName: "heart.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(StaffTheme.rose)
                                .clipShape(Circle())
                        }
                    }

                    Text(controller.statusMessage)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(controller.isOnAir ? StaffTheme.emerald : StaffTheme.gold)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Color.black.opacity(0.65))
                        .clipShape(Capsule())

                    TextField("Live Stage Title", text: $stageTitle)
                        .font(.caption.weight(.semibold))
                        .padding(10)
                        .background(Color.black.opacity(0.65))
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.22), lineWidth: 1))

                    HStack(spacing: 10) {
                        Button {
                            Task {
                                await controller.toggleLiveSession(title: stageTitle)
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            }
                        } label: {
                            HStack(spacing: 8) {
                                if controller.isStartingLive {
                                    ProgressView().tint(.black)
                                } else {
                                    Image(systemName: controller.isOnAir ? "stop.circle.fill" : "dot.radiowaves.left.and.right")
                                }
                                Text(controller.isOnAir ? "End Live" : (controller.isStartingLive ? "Connecting..." : "Go Live on Stage"))
                                    .fontWeight(.heavy)
                            }
                            .font(.subheadline)
                            .foregroundStyle(controller.isOnAir ? .white : .black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(controller.isOnAir ? StaffPalette.danger : StaffTheme.gold)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .disabled(controller.isStartingLive)

                        if controller.stageMode == .pkBattle {
                            Button {
                                Task { await controller.startOrResetPkBattle(opponent: pkRivalInput) }
                            } label: {
                                HStack(spacing: 5) {
                                    if controller.isPkLoading {
                                        ProgressView().tint(.white)
                                    } else {
                                        Image(systemName: controller.isPkActive ? "stop.fill" : "bolt.fill")
                                    }
                                    Text(controller.isPkActive ? "End PK" : "Start PK")
                                        .fontWeight(.heavy)
                                }
                                .font(.caption)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 13)
                                .background(controller.isPkActive ? StaffPalette.coral : StaffTheme.rose)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                            }
                            .disabled(controller.isPkLoading)
                        }
                    }
                }
                .padding(16)
                .background(
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.88)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
        }
        .alert(
            "Invite Co-Host to Seat #\(inviteSeatTarget ?? 2)",
            isPresented: Binding(
                get: { inviteSeatTarget != nil },
                set: { if !$0 { inviteSeatTarget = nil } }
            )
        ) {
            TextField("Stylist / Partner Name", text: $inviteGuestName)
            Button("Cancel", role: .cancel) { inviteSeatTarget = nil }
            Button("Invite") {
                let seat = inviteSeatTarget ?? 2
                let name = inviteGuestName
                inviteSeatTarget = nil
                inviteGuestName = ""
                Task { await controller.inviteCoHost(seatId: seat, name: name) }
            }
        }
        .onAppear {
            controller.startPreview()
        }
        .onDisappear {
            controller.stopSession()
        }
    }

    @ViewBuilder
    private var soloCameraCanvas: some View {
        if !controller.cameraUnavailable {
            StaffCameraPreviewRepresentable(session: controller.session)
                .ignoresSafeArea()
        } else {
            VStack(spacing: 14) {
                Image(systemName: "video.slash.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(StaffTheme.gold)
                Text("Live Camera Preview Unavailable")
                    .font(.headline.weight(.heavy))
                    .foregroundStyle(.white)
                Text("Running on Simulator or camera access is disabled. Stage controls, Co-Host Grid & PK Battle remain active.")
                    .font(.caption)
                    .foregroundStyle(StaffTheme.textMuted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)
                Button("Retry Camera") {
                    controller.startPreview()
                }
                .font(.caption.weight(.bold))
                .foregroundStyle(.black)
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .background(StaffTheme.gold)
                .clipShape(Capsule())
            }
        }
    }

    private var coHostFourSeatGridCanvas: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            ForEach(controller.coHostSeats) { seat in
                ZStack {
                    if seat.isHost && !controller.cameraUnavailable {
                        StaffCameraPreviewRepresentable(session: controller.session)
                    } else {
                        LinearGradient(
                            colors: [Color(hex: 0x1E1B2E), Color(hex: 0x0F131C)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    }

                    if !seat.isOccupied {
                        Button {
                            inviteGuestName = ""
                            inviteSeatTarget = seat.id
                        } label: {
                            VStack(spacing: 8) {
                                Image(systemName: "person.badge.plus")
                                    .font(.title2)
                                    .foregroundStyle(StaffTheme.gold)
                                Text("Seat #\(seat.id)")
                                    .font(.caption.weight(.heavy))
                                    .foregroundStyle(.white)
                                Text("Tap to Invite Co-Host")
                                    .font(.system(size: 10))
                                    .foregroundStyle(StaffTheme.textMuted)
                            }
                        }
                        .buttonStyle(.plain)
                    } else {
                        VStack {
                            HStack {
                                Text(seat.isHost ? "HOST" : "SEAT #\(seat.id)")
                                    .font(.system(size: 9, weight: .black))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(seat.isHost ? StaffTheme.gold : StaffTheme.rose)
                                    .clipShape(Capsule())
                                Spacer()
                                Button {
                                    controller.toggleSeatMute(seatId: seat.id)
                                } label: {
                                    Image(systemName: seat.isMuted ? "mic.slash.fill" : "mic.fill")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(seat.isMuted ? StaffPalette.danger : .white)
                                        .frame(width: 26, height: 26)
                                        .background(Color.black.opacity(0.6))
                                        .clipShape(Circle())
                                }
                                if !seat.isHost {
                                    Button {
                                        controller.kickCoHost(seatId: seat.id)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(.white)
                                            .frame(width: 26, height: 26)
                                            .background(StaffPalette.danger.opacity(0.85))
                                            .clipShape(Circle())
                                    }
                                }
                            }
                            .padding(8)

                            Spacer()

                            if !seat.isHost || controller.cameraUnavailable {
                                Circle()
                                    .fill(StaffTheme.gold.opacity(0.22))
                                    .frame(width: 48, height: 48)
                                    .overlay(
                                        Text(String(seat.guestName.prefix(1)).uppercased())
                                            .font(.headline.weight(.black))
                                            .foregroundStyle(StaffTheme.gold)
                                    )
                                Spacer()
                            }

                            HStack {
                                Text(seat.guestName)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.6))
                        }
                    }
                }
                .frame(minHeight: 155, maxHeight: 205)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(seat.isOccupied ? StaffTheme.gold.opacity(0.75) : Color.white.opacity(0.2), lineWidth: 1.2)
                )
            }
        }
    }

    private var pkBattleSplitCanvas: some View {
        let total = max(1, controller.pkHostScore + controller.pkOpponentScore)
        let hostRatio = controller.pkHostScore == controller.pkOpponentScore
            ? 0.5
            : CGFloat(controller.pkHostScore) / CGFloat(total)

        return VStack(spacing: 10) {
            // PK Scoreboard + 5m Countdown Timer
            VStack(spacing: 6) {
                HStack {
                    Text("YOU: \(controller.pkHostScore)")
                        .font(.caption2.weight(.black))
                        .foregroundStyle(StaffTheme.rose)
                    Spacer()
                    HStack(spacing: 5) {
                        Image(systemName: "bolt.fill")
                            .foregroundStyle(StaffTheme.gold)
                        Text("PK • \(formattedPkTimer)")
                            .font(.caption.monospacedDigit().weight(.black))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.75))
                    .clipShape(Capsule())
                    Spacer()
                    Text("\(controller.pkOpponentName): \(controller.pkOpponentScore)")
                        .font(.caption2.weight(.black))
                        .foregroundStyle(StaffTheme.gold)
                        .lineLimit(1)
                }

                GeometryReader { geo in
                    HStack(spacing: 0) {
                        Rectangle()
                            .fill(StaffTheme.rose)
                            .frame(width: max(18, geo.size.width * hostRatio))
                        Rectangle()
                            .fill(StaffTheme.gold)
                    }
                }
                .frame(height: 10)
                .clipShape(Capsule())
            }
            .padding(10)
            .background(Color.black.opacity(0.72))
            .clipShape(RoundedRectangle(cornerRadius: 14))

            // Split-Screen Dual Host Stage
            HStack(spacing: 6) {
                ZStack(alignment: .bottomLeading) {
                    if !controller.cameraUnavailable {
                        StaffCameraPreviewRepresentable(session: controller.session)
                    } else {
                        Color(hex: 0x1A1025)
                    }
                    Text("YOU (HOST)")
                        .font(.caption2.weight(.black))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(StaffTheme.rose.opacity(0.88))
                        .clipShape(Capsule())
                        .padding(8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(StaffTheme.rose, lineWidth: 1.5))

                ZStack(alignment: .bottomTrailing) {
                    LinearGradient(
                        colors: [Color(hex: 0x241B12), Color(hex: 0x0F131C)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    VStack(spacing: 8) {
                        Circle()
                            .fill(StaffTheme.gold.opacity(0.22))
                            .frame(width: 56, height: 56)
                            .overlay(
                                Image(systemName: "crown.fill")
                                    .font(.title3)
                                    .foregroundStyle(StaffTheme.gold)
                            )
                        Text(controller.pkOpponentName)
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 8)
                        Text(controller.isPkActive ? "PK Relay Connected" : "Ready for 5m PK")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(StaffTheme.gold)
                    }
                    Text("CHALLENGER")
                        .font(.caption2.weight(.black))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(StaffTheme.gold)
                        .clipShape(Capsule())
                        .padding(8)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(StaffTheme.gold, lineWidth: 1.5))
            }
        }
    }
}

// MARK: - Reel Comments Sheet (Content Safety Validated)

struct StaffReelCommentsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let reelId: Int
    @State private var comments: [[String: Any]] = []
    @State private var draft = ""
    @State private var isLoading = true
    @State private var moderationBanner: String?
    @State private var blockedCommentIds: Set<Int> = []

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let banner = moderationBanner {
                    Text(banner)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(10)
                        .background(StaffTheme.gold)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }

                if isLoading {
                    Spacer()
                    ProgressView().tint(StaffTheme.rose)
                    Spacer()
                } else if comments.isEmpty {
                    Spacer()
                    Text("No comments yet. Start the conversation!")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                    Spacer()
                } else {
                    List {
                        ForEach(Array(comments.enumerated()), id: \.offset) { _, c in
                            let authorId = commentAuthorId(c)
                            let commentId = c.int("id")
                            let isOwnComment = authorId > 0 && authorId == StaffSessionStore.shared.userId

                            HStack(alignment: .top, spacing: 10) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(c.string("user_name", fallback: c.dict("user")?.string("name") ?? "Client"))
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(StaffTheme.gold)
                                    Text(c.string("comment", fallback: c.string("body")))
                                        .font(.subheadline)
                                        .foregroundStyle(.white)
                                }
                                Spacer()
                                if !isOwnComment {
                                    Menu {
                                        Menu("Report Content") {
                                            Button("Spam") { reportComment(c, reason: "Spam") }
                                            Button("Inappropriate Content") { reportComment(c, reason: "Inappropriate Content") }
                                            Button("Harassment or Abuse") { reportComment(c, reason: "Harassment or Abuse") }
                                        }
                                        Button(role: .destructive) {
                                            blockCommentCreator(c, commentId: commentId, authorId: authorId)
                                        } label: {
                                            Label("Block Creator", systemImage: "hand.raised.fill")
                                        }
                                    } label: {
                                        Image(systemName: "ellipsis")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(StaffTheme.textMuted)
                                            .frame(width: 28, height: 28)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .listRowBackground(StaffTheme.surface)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }

                HStack(spacing: 10) {
                    TextField("Add a comment...", text: $draft)
                        .padding(10)
                        .background(StaffTheme.surfaceElevated)
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(Capsule())
                    Button("Post") {
                        let text = draft.trimmingCharacters(in: .whitespaces)
                        guard !text.isEmpty else { return }
                        if let violation = StaffContentSafetyFilter.validatePublicText(text) {
                            moderationBanner = violation
                            return
                        }
                        draft = ""
                        Task {
                            _ = try? await StaffAPIClient.shared.post("reels/\(reelId)/comments", body: ["comment": text, "body": text])
                            await loadComments()
                        }
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(StaffTheme.rose)
                }
                .padding(12)
                .background(StaffTheme.surface)
            }
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationTitle("Reel Comments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                await loadComments()
            }
        }
        .preferredColorScheme(.dark)
    }

    private func commentAuthorId(_ c: [String: Any]) -> Int {
        c.int("user_id") > 0 ? c.int("user_id") : (c.dict("user")?.int("id") ?? 0)
    }

    private func filterBlockedComments() {
        let blockedUsers = StaffModerationStore.blockedUserIds()
        comments.removeAll { c in
            let uid = commentAuthorId(c)
            let cid = c.int("id")
            return (uid > 0 && blockedUsers.contains(uid)) || (cid > 0 && blockedCommentIds.contains(cid))
        }
    }

    private func reportComment(_ c: [String: Any], reason: String) {
        let cid = c.int("id")
        let uid = commentAuthorId(c)
        moderationBanner = "Comment reported (\(reason)). Our safety team will review within 24h."
        Task {
            await StaffModerationStore.reportContent(
                targetType: "reel_comment",
                targetId: cid > 0 ? "\(cid)" : "reel_\(reelId)",
                reportedUserId: uid,
                reason: reason
            )
        }
    }

    private func blockCommentCreator(_ c: [String: Any], commentId: Int, authorId: Int) {
        if commentId > 0 { blockedCommentIds.insert(commentId) }
        StaffModerationStore.setBlocked(blocked: true, userId: authorId)
        filterBlockedComments()
        moderationBanner = "User blocked and comments hidden."
        if authorId > 0 {
            Task {
                await StaffModerationStore.syncBlockServer(userId: authorId, blocked: true, reason: "blocked_from_reel_comments")
            }
        }
    }

    private func loadComments() async {
        isLoading = true
        if let res = try? await StaffAPIClient.shared.get("reels/\(reelId)/comments") {
            comments = res.dictArray("comments").isEmpty ? res.dictArray("data") : res.dictArray("comments")
            filterBlockedComments()
        }
        isLoading = false
    }
}
