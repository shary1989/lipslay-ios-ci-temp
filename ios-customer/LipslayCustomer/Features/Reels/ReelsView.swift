import SwiftUI
import AVFoundation
import PhotosUI
import UIKit

// MARK: - LOCK-156..LOCK-171 Reel Media Quality, Video Detection & Prohibited Adult-Text Moderation

enum CustomerReelMediaHelper {
    /// Upgrades low-res query parameters (`w=1440`/`1080`, `q=95`/`80`) based on HD toggle and forces `https://`.
    static func upgradeReelImageUrlToMaxQuality(_ raw: String, hd: Bool = true) -> String {
        var url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return "" }
        if url.hasPrefix("http://") {
            url = "https://" + url.dropFirst("http://".count)
        } else if !url.hasPrefix("https://") {
            url = "https://lipslay.ae/\(url.trimmingCharacters(in: CharacterSet(charactersIn: "/")))"
        }
        let targetW = hd ? "w=1440" : "w=960"
        let targetQ = hd ? "q=95" : "q=80"
        url = url.replacingOccurrences(of: "w=400", with: targetW)
        url = url.replacingOccurrences(of: "w=600", with: targetW)
        url = url.replacingOccurrences(of: "w=800", with: targetW)
        url = url.replacingOccurrences(of: "q=60", with: targetQ)
        url = url.replacingOccurrences(of: "q=75", with: targetQ)
        return url
    }

    static func isReelVideoMedia(url: String, mediaType: String = "") -> Bool {
        let lower = url.lowercased()
        if lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg") || lower.hasSuffix(".png") || lower.hasSuffix(".webp") || lower.contains("/staff-images/") {
            return false
        }
        if lower.hasSuffix(".mp4") || lower.hasSuffix(".mov") || lower.hasSuffix(".m3u8") || lower.hasSuffix(".webm") {
            return true
        }
        return mediaType.lowercased() == "video" && !lower.isEmpty
    }

    /// Strict UAE family & App Store UGC prohibited adult-text guard.
    private static let prohibitedAdultTerms: [String] = [
        "porn", "xxx", "nsfw", "onlyfans", "escort", "nude", "nudity",
        "sexvideo", "erotic", "stripclub", "camgirl", "hookup", "happy ending"
    ]

    static func containsProhibitedAdultText(_ input: String) -> Bool {
        let normalized = input.lowercased()
        return prohibitedAdultTerms.contains { term in
            normalized.contains(term)
        }
    }
}

// MARK: - 720p H.264 `.mp4` Video Upload Compressor

enum ReelH264VideoCompressor {
    static func compressTo720pMP4(data: Data, inputExtension: String = "mov") async -> Data {
        let cleanExt = inputExtension.isEmpty ? "mov" : inputExtension
        let srcURL = FileManager.default.temporaryDirectory.appendingPathComponent("reel_in_\(UUID().uuidString).\(cleanExt)")
        let dstURL = FileManager.default.temporaryDirectory.appendingPathComponent("reel_out_\(UUID().uuidString).mp4")
        defer {
            try? FileManager.default.removeItem(at: srcURL)
            try? FileManager.default.removeItem(at: dstURL)
        }
        do {
            try data.write(to: srcURL, options: .atomic)
            let asset = AVURLAsset(url: srcURL)
            guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1280x720)
                ?? AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetMediumQuality) else {
                return data
            }
            session.outputURL = dstURL
            session.outputFileType = .mp4
            session.shouldOptimizeForNetworkUse = true
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                session.exportAsynchronously {
                    cont.resume()
                }
            }
            if session.status == .completed,
               let compressed = try? Data(contentsOf: dstURL),
               !compressed.isEmpty {
                return compressed
            }
            return data
        } catch {
            return data
        }
    }
}

// MARK: - Models

enum ReelsFeedTab: String, CaseIterable, Identifiable {
    case forYou = "For You"
    case following = "Following"
    case friends = "Friends"

    var id: String { rawValue }
}

enum ReelsAudienceFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case experts = "★ Experts"
    case community = "✨ Community"
    case saved = "Saved"

    var id: String { rawValue }
}

struct BeautyReelItem: Identifiable, Equatable {
    let id: Int
    let authorId: Int
    let authorName: String
    let authorAvatar: String
    let authorRole: String
    let isExpertCreator: Bool
    var caption: String
    var serviceId: Int
    var serviceTag: String
    var servicePrice: Double
    let musicTitle: String
    let audioUrl: String
    var likesCount: Int
    var commentsCount: Int
    var viewsCount: Int
    var isLiked: Bool
    var isSaved: Bool
    var isFollowing: Bool
    var isPinned: Bool
    var visibility: String
    var isDraft: Bool
    let thumbnailPath: String
    let videoUrl: String
    let isVideo: Bool
}

struct ReelCommentRow: Identifiable {
    let id: Int
    var userId: Int = 0
    let userName: String
    let userAvatar: String
    let text: String
    let timeAgo: String
}

struct ReelMusicTrack: Identifiable, Equatable {
    let id: String
    let title: String
    let artist: String
    let category: String
    let durationSeconds: Int
    let durationLabel: String
    let coverUrl: String
    let audioUrl: String
    let licenseType: String
    let isCopyrightFreeVerified: Bool

    static func from(_ json: LipslayJSON, index: Int) -> ReelMusicTrack {
        let dur = json.int("duration_seconds", default: json.int("duration", default: 30))
        return ReelMusicTrack(
            id: json.string("id", default: "track-\(index)"),
            title: json.string("title", default: json.string("name", default: "Dubai Golden Hour")),
            artist: json.string("artist", default: json.string("attribution", default: "Lipslay Sound Studio")),
            category: json.string("category"),
            durationSeconds: dur,
            durationLabel: json.string("duration_label", default: "\(dur)s"),
            coverUrl: MediaURL.resolve(json.string("cover_url")),
            audioUrl: MediaURL.resolve(json.string("audio_url", default: json.string("url"))),
            licenseType: json.string("license_type", default: "Lipslay Original CC0"),
            isCopyrightFreeVerified: json.bool("is_copyright_free_verified", default: false)
        )
    }
}

// MARK: - 3-Player `AVPlayer` Pool + Photo-Reel `audio_url` Player (Immediate Streaming + Background Caching)

private final class ReelPlayerContainerUIView: UIView {
    override class var layerClass: AnyClass {
        AVPlayerLayer.self
    }

    var playerLayer: AVPlayerLayer {
        layer as! AVPlayerLayer
    }
}

private struct ReelLoopingVideoView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> ReelPlayerContainerUIView {
        let view = ReelPlayerContainerUIView()
        view.backgroundColor = .clear
        view.playerLayer.player = player
        view.playerLayer.videoGravity = Self.smartGravity(for: player)
        return view
    }

    func updateUIView(_ uiView: ReelPlayerContainerUIView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
        uiView.playerLayer.videoGravity = Self.smartGravity(for: player)
    }

    private static func smartGravity(for player: AVPlayer) -> AVLayerVideoGravity {
        guard let track = player.currentItem?.asset.tracks(withMediaType: .video).first else {
            return .resizeAspectFill
        }
        let transformed = track.naturalSize.applying(track.preferredTransform)
        let w = abs(transformed.width)
        let h = abs(transformed.height)
        if w > 0 && h > 0 && (w / h) >= 0.85 {
            // Landscape or square clip: never crop awkwardly
            return .resizeAspect
        }
        return .resizeAspectFill
    }
}

@MainActor
final class ReelPlayerPool: ObservableObject {
    private final class Slot {
        let player: AVPlayer
        var assignedReelId: Int?
        var assignedURLString: String?
        var endObserver: NSObjectProtocol?
        var timeObserver: Any?

        init() {
            let p = AVPlayer()
            p.automaticallyWaitsToMinimizeStalling = false
            p.actionAtItemEnd = .none
            self.player = p
        }
    }

    private let slots: [Slot] = [Slot(), Slot(), Slot()]
    private let photoAudioPlayer = AVPlayer()
    private var photoAudioEndObserver: NSObjectProtocol?
    private var loadedPhotoAudioUrl: String?

    @Published var activeReelId: Int?
    @Published var activeProgress: Double = 0
    @Published var readyReelIds: Set<Int> = []
    @Published var isPausedManually = false
    @Published var isExternallySuspended = false

    func player(for reelId: Int) -> AVPlayer? {
        slots.first(where: { $0.assignedReelId == reelId })?.player
    }

    func updateWindow(
        reels: [BeautyReelItem],
        activeId: Int?,
        isMuted: Bool,
        isHD: Bool,
        suspended: Bool
    ) {
        self.activeReelId = activeId
        self.isExternallySuspended = suspended

        guard let activeId, let centerIdx = reels.firstIndex(where: { $0.id == activeId }) else {
            pauseAll()
            return
        }

        isPausedManually = false
        var windowIndices: [Int] = [centerIdx]
        if centerIdx > 0 { windowIndices.append(centerIdx - 1) }
        if centerIdx + 1 < reels.count { windowIndices.append(centerIdx + 1) }

        let windowReelIds = Set(windowIndices.map { reels[$0].id })

        // Free any slot outside the 3-reel window (prev / current / next)
        for slot in slots {
            if let rid = slot.assignedReelId, !windowReelIds.contains(rid) {
                releaseSlot(slot)
            }
        }

        // Warm or play each video reel in the 3-item window
        for idx in windowIndices {
            let item = reels[idx]
            guard item.isVideo, !item.videoUrl.isEmpty else { continue }
            let resolved = MediaURL.resolve(item.videoUrl)
            guard !resolved.isEmpty, let remoteURL = URL(string: resolved) else { continue }

            let slot = slots.first(where: { $0.assignedReelId == item.id })
                ?? slots.first(where: { $0.assignedReelId == nil })
                ?? slots.last!

            if slot.assignedReelId != item.id || slot.assignedURLString != resolved {
                releaseSlot(slot)
                slot.assignedReelId = item.id
                slot.assignedURLString = resolved

                // Stream immediately (0ms blocking!) while VideoCacheManager caches to disk in background!
                let immediateURL = VideoCacheManager.shared.immediatePlayableURL(for: remoteURL)
                let avItem = AVPlayerItem(url: immediateURL)
                avItem.preferredForwardBufferDuration = 1.5
                avItem.preferredPeakBitRate = isHD ? 0 : 1_800_000
                slot.player.replaceCurrentItem(with: avItem)

                let targetReelId = item.id
                slot.endObserver = NotificationCenter.default.addObserver(
                    forName: .AVPlayerItemDidPlayToEndTime,
                    object: avItem,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self,
                              let activeSlot = self.slots.first(where: { $0.assignedReelId == targetReelId }) else { return }
                        activeSlot.player.seek(to: .zero)
                        if self.activeReelId == targetReelId && !self.isPausedManually && !self.isExternallySuspended {
                            activeSlot.player.play()
                        }
                    }
                }

                let interval = CMTime(seconds: 0.2, preferredTimescale: 600)
                slot.timeObserver = slot.player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] current in
                    let currentSeconds = current.seconds
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        if currentSeconds > 0.04 {
                            self.readyReelIds.insert(targetReelId)
                        }
                        if self.activeReelId == targetReelId,
                           let activeSlot = self.slots.first(where: { $0.assignedReelId == targetReelId }),
                           let dur = activeSlot.player.currentItem?.duration.seconds,
                           dur.isFinite && dur > 0 {
                            self.activeProgress = min(1.0, max(0.0, currentSeconds / dur))
                        }
                    }
                }
            } else {
                slot.player.currentItem?.preferredPeakBitRate = isHD ? 0 : 1_800_000
            }

            slot.player.isMuted = isMuted
            if item.id == activeId && !suspended && !isPausedManually {
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
                slot.player.play()
            } else {
                slot.player.pause()
            }
        }

        // Photo-Reel background `audio_url` playback
        guard reels.indices.contains(centerIdx) else {
            stopPhotoAudio()
            return
        }
        let activeReel = reels[centerIdx]
        if !activeReel.isVideo && !activeReel.audioUrl.isEmpty {
            configurePhotoAudio(rawUrl: activeReel.audioUrl, isMuted: isMuted, shouldPlay: !suspended && !isPausedManually)
        } else {
            stopPhotoAudio()
        }
    }

    func setSuspended(_ suspended: Bool, isMuted: Bool) {
        isExternallySuspended = suspended
        for slot in slots {
            slot.player.isMuted = isMuted
            if suspended {
                slot.player.pause()
            } else if slot.assignedReelId == activeReelId && !isPausedManually {
                slot.player.play()
            }
        }
        photoAudioPlayer.isMuted = isMuted
        if suspended {
            photoAudioPlayer.pause()
        } else if loadedPhotoAudioUrl != nil && !isPausedManually {
            photoAudioPlayer.play()
        }
    }

    func updateMuteAndBitrate(isMuted: Bool, isHD: Bool) {
        for slot in slots {
            slot.player.isMuted = isMuted
            slot.player.currentItem?.preferredPeakBitRate = isHD ? 0 : 1_800_000
        }
        photoAudioPlayer.isMuted = isMuted
    }

    func toggleManualPlayPause() {
        isPausedManually.toggle()
        if let slot = slots.first(where: { $0.assignedReelId == activeReelId }) {
            if isPausedManually || isExternallySuspended {
                slot.player.pause()
            } else {
                slot.player.play()
            }
        }
        if loadedPhotoAudioUrl != nil {
            if isPausedManually || isExternallySuspended {
                photoAudioPlayer.pause()
            } else {
                photoAudioPlayer.play()
            }
        }
    }

    func setActivePlaybackRate(_ rate: Float) {
        if let slot = slots.first(where: { $0.assignedReelId == activeReelId }) {
            if !isPausedManually && !isExternallySuspended {
                slot.player.rate = rate
            }
        }
    }

    func pauseAll() {
        for slot in slots {
            slot.player.pause()
        }
        photoAudioPlayer.pause()
    }

    func tearDownAll() {
        for slot in slots {
            releaseSlot(slot)
        }
        stopPhotoAudio()
    }

    private func configurePhotoAudio(rawUrl: String, isMuted: Bool, shouldPlay: Bool) {
        let resolved = MediaURL.resolve(rawUrl)
        guard !resolved.isEmpty, let url = URL(string: resolved) else {
            stopPhotoAudio()
            return
        }
        photoAudioPlayer.isMuted = isMuted
        if loadedPhotoAudioUrl != resolved {
            stopPhotoAudio()
            loadedPhotoAudioUrl = resolved
            let item = AVPlayerItem(url: url)
            photoAudioPlayer.replaceCurrentItem(with: item)
            photoAudioEndObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.photoAudioPlayer.seek(to: .zero)
                    if !self.isPausedManually && !self.isExternallySuspended {
                        self.photoAudioPlayer.play()
                    }
                }
            }
        }
        if shouldPlay {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
            photoAudioPlayer.play()
        } else {
            photoAudioPlayer.pause()
        }
    }

    private func stopPhotoAudio() {
        photoAudioPlayer.pause()
        if let obs = photoAudioEndObserver {
            NotificationCenter.default.removeObserver(obs)
            photoAudioEndObserver = nil
        }
        photoAudioPlayer.replaceCurrentItem(with: nil)
        loadedPhotoAudioUrl = nil
    }

    private func releaseSlot(_ slot: Slot) {
        slot.player.pause()
        if let obs = slot.endObserver {
            NotificationCenter.default.removeObserver(obs)
            slot.endObserver = nil
        }
        if let tObs = slot.timeObserver {
            slot.player.removeTimeObserver(tObs)
            slot.timeObserver = nil
        }
        if let rid = slot.assignedReelId {
            readyReelIds.remove(rid)
        }
        slot.player.replaceCurrentItem(with: nil)
        slot.assignedReelId = nil
        slot.assignedURLString = nil
    }
}

// MARK: - ViewModel (`LOCK-156..LOCK-171` + Zero Fake Reels + Infinite Pagination + Creator Studio)

@MainActor
final class ReelsViewModel: ObservableObject {
    @Published var feedTab: ReelsFeedTab = .forYou
    @Published var audienceFilter: ReelsAudienceFilter = .all
    @Published var isHDQuality: Bool = true

    @Published var reels: [BeautyReelItem] = []
    @Published var myStudioReels: [BeautyReelItem] = []
    @Published var creatorGiftBalanceAed: Double = 0
    @Published var exchangeableGiftIds: [Int] = []
    @Published var isLoading = false
    @Published var isLoadingMore = false
    @Published var isMuted = false

    @Published var currentPage: Int = 1
    @Published var hasMorePages: Bool = true

    @Published var activeReelForComments: BeautyReelItem?
    @Published var comments: [ReelCommentRow] = []
    @Published var newCommentText: String = ""
    @Published var isPostingComment = false

    @Published var activeReelForShare: BeautyReelItem?
    @Published var activeReelForGift: BeautyReelItem?
    @Published var activeReelForSafety: BeautyReelItem?
    @Published var activeCreatorProfileReel: BeautyReelItem?

    @Published var showCameraStudio = false
    @Published var showCreatorStudioManager = false
    @Published var giftToastBanner: String?
    @Published var blockedUserIds: Set<Int> = []

    private var viewedReelIds: Set<Int> = []
    private let api = AppEnvironment.shared.api

    var displayedReels: [BeautyReelItem] {
        let base = reels.filter { !$0.isDraft && !blockedUserIds.contains($0.authorId) }
        let tabFiltered: [BeautyReelItem] = {
            switch feedTab {
            case .forYou:
                return base
            case .following:
                let f = base.filter { $0.isFollowing }
                return f.isEmpty ? base.filter { $0.isFollowing } : f
            case .friends:
                return base.filter { $0.isFollowing || (SessionStore.shared.userId > 0 && $0.authorId == SessionStore.shared.userId) }
            }
        }()

        switch audienceFilter {
        case .all:
            return tabFiltered
        case .experts:
            return tabFiltered.filter { $0.isExpertCreator }
        case .community:
            return tabFiltered.filter { !$0.isExpertCreator }
        case .saved:
            return tabFiltered.filter { $0.isSaved }
        }
    }

    func loadReels(forceRefresh: Bool = false) async {
        isLoading = true
        currentPage = 1
        hasMorePages = true
        defer { isLoading = false }

        let feedParam: String = {
            switch feedTab {
            case .following: return "&feed=following&following=1"
            case .friends: return "&tab=friends&feed=friends"
            case .forYou: return ""
            }
        }()
        do {
            let v2Root = try? await api.get("/reels/v2/feed?page=1&slim=1&compact=1\(feedParam)", ttlSeconds: forceRefresh ? 0 : 20)
            let v2Parsed = v2Root.map { Self.parseReels(from: $0, hd: isHDQuality) } ?? []
            if !v2Parsed.isEmpty {
                reels = v2Parsed
                hasMorePages = v2Parsed.count >= 12
                prefetchInitialVideos()
            } else {
                let root = try await api.get("/reels?page=1&per_page=20&mine=0\(feedParam)", ttlSeconds: forceRefresh ? 0 : 20)
                let parsed = Self.parseReels(from: root, hd: isHDQuality)
                // STRICT INTEGRITY: Zero fake 901..903 reels!
                reels = parsed
                hasMorePages = parsed.count >= 12
                prefetchInitialVideos()
            }
        } catch {
            if forceRefresh { reels = [] }
        }

        if SessionStore.shared.isLoggedIn {
            await loadMyStudioReels()
        }
    }

    func loadNextPageIfNeeded(currentActiveId: Int?) async {
        guard !isLoading, !isLoadingMore, hasMorePages, let currentActiveId else { return }
        let list = displayedReels
        guard let idx = list.firstIndex(where: { $0.id == currentActiveId }),
              list.indices.contains(idx),
              idx >= max(0, list.count - 3) else { return }

        isLoadingMore = true
        defer { isLoadingMore = false }

        let nextPage = currentPage + 1
        let feedParam: String = {
            switch feedTab {
            case .following: return "&feed=following&following=1"
            case .friends: return "&tab=friends&feed=friends"
            case .forYou: return ""
            }
        }()
        let v2Root = try? await api.get("/reels/v2/feed?page=\(nextPage)&slim=1&compact=1\(feedParam)", ttlSeconds: 0)
        let v2Parsed = v2Root.map { Self.parseReels(from: $0, hd: isHDQuality) } ?? []
        let parsed: [BeautyReelItem]
        if !v2Parsed.isEmpty {
            parsed = v2Parsed
        } else if let root = try? await api.get("/reels?page=\(nextPage)&per_page=20&mine=0\(feedParam)", ttlSeconds: 0) {
            parsed = Self.parseReels(from: root, hd: isHDQuality)
        } else {
            hasMorePages = false
            return
        }

        if parsed.isEmpty {
            hasMorePages = false
            return
        }
        currentPage = nextPage
        let existingIds = Set(reels.map(\.id))
        let newItems = parsed.filter { !existingIds.contains($0.id) }
        if newItems.isEmpty {
            hasMorePages = false
        } else {
            reels.append(contentsOf: newItems)
        }
    }

    func loadMyStudioReels() async {
        guard SessionStore.shared.isLoggedIn else { return }
        if let mineRoot = try? await api.get("/reels?page=1&per_page=50&mine=1", ttlSeconds: 0) {
            myStudioReels = Self.parseReels(from: mineRoot, hd: isHDQuality)
            let giftBal = mineRoot.double("gift_balance", default: mineRoot.json("meta").double("gift_balance", default: 0))
            if giftBal > 0 { creatorGiftBalanceAed = giftBal }
            let rawGifts = !mineRoot.jsonArray("gifts").isEmpty ? mineRoot.jsonArray("gifts") : mineRoot.jsonArray("received_gifts")
            exchangeableGiftIds = rawGifts.map { $0.int("id") }.filter { $0 > 0 }
        }
    }

    static func parseReels(from root: LipslayJSON, hd: Bool = true) -> [BeautyReelItem] {
        var rows = root.jsonArray("reels")
        if rows.isEmpty { rows = root.jsonArray("data") }
        if rows.isEmpty { rows = root.json("data").jsonArray("reels") }
        if rows.isEmpty { rows = root.json("data").jsonArray("data") }

        return rows.compactMap { r -> BeautyReelItem? in
            let id = r.int("id", default: r.int("reel_id", default: 0))
            guard id > 0 else { return nil }
            let userObj = r.json("user").object != nil ? r.json("user") : r.json("author")
            let authorId = r.int("user_id", default: r.int("expert_id", default: userObj.int("id", default: 0)))
            let author = [
                r.string("author_name"),
                r.string("user_name"),
                userObj.string("name")
            ].first(where: { !$0.isEmpty }) ?? "Lipslay Creator"
            let avatar = MediaURL.resolve(
                r.string("author_avatar", default: userObj.string("avatar", default: userObj.string("profile_image")))
            )
            let role = [
                r.string("author_role"),
                r.string("category"),
                userObj.string("specialty"),
                userObj.string("role")
            ].first(where: { !$0.isEmpty }) ?? "Community"
            let isExpert = r.bool("is_expert", default: r.bool("is_staff", default: userObj.bool("is_staff", default: role.lowercased().contains("expert") || role.lowercased().contains("staff") || role.lowercased().contains("specialist"))))

            let caption = [
                r.string("caption"),
                r.string("description"),
                r.string("title")
            ].first(where: { !$0.isEmpty }) ?? ""
            let svcObj = r.json("service")
            let svcId = r.int("service_id", default: svcObj.int("id", default: 0))
            let tag = !r.string("service_name").isEmpty
                ? r.string("service_name")
                : (!svcObj.string("name").isEmpty ? svcObj.string("name") : r.string("service_tag"))
            let svcPrice = r.double("service_price", default: svcObj.double("price", default: 0))

            let musicObj = r.json("music")
            let music = musicObj.string("title", default: r.string("music_title", default: "Original Audio"))
            let rawAudio = !r.string("audio_url").isEmpty ? r.string("audio_url") : musicObj.string("audio_url", default: musicObj.string("url"))
            let resolvedAudio = MediaURL.resolve(rawAudio)

            // STRICT INTEGRITY: Default counts to 0 (NEVER fake 128 / 14 / 420!)
            let likes = max(0, r.int("likes_count", default: r.int("likes", default: 0)))
            let comms = max(0, r.int("comments_count", default: r.int("comments", default: 0)))
            let views = max(0, r.int("views_count", default: r.int("views", default: 0)))
            let liked = r.bool("is_liked", default: r.bool("liked", default: false))
            let saved = r.bool("is_saved", default: r.bool("saved", default: false))
            let following = r.bool("is_following", default: userObj.bool("is_following", default: false))
            let pinned = r.bool("is_pinned", default: r.bool("pinned", default: false))
            let vis = r.string("visibility", default: r.string("status", default: "public")).lowercased()
            let isDraft = vis == "draft"

            let rawThumb = [
                r.string("thumbnail"),
                r.string("thumbnail_url"),
                r.string("cover_url"),
                r.string("image")
            ].first(where: { !$0.isEmpty }) ?? ""
            let thumb = CustomerReelMediaHelper.upgradeReelImageUrlToMaxQuality(rawThumb, hd: hd)
            let rawVid = [
                r.string("video_url"),
                r.string("stream_url"),
                r.string("media_url"),
                r.string("url")
            ].first(where: { !$0.isEmpty }) ?? ""
            let resolvedVid = MediaURL.resolve(rawVid)
            let isVid = CustomerReelMediaHelper.isReelVideoMedia(
                url: resolvedVid.isEmpty ? thumb : resolvedVid,
                mediaType: r.string("media_type")
            )
            return BeautyReelItem(
                id: id,
                authorId: authorId,
                authorName: author,
                authorAvatar: avatar,
                authorRole: role,
                isExpertCreator: isExpert,
                caption: caption,
                serviceId: svcId,
                serviceTag: tag,
                servicePrice: svcPrice,
                musicTitle: music,
                audioUrl: resolvedAudio,
                likesCount: likes,
                commentsCount: comms,
                viewsCount: views,
                isLiked: liked,
                isSaved: saved,
                isFollowing: following,
                isPinned: pinned,
                visibility: vis,
                isDraft: isDraft,
                thumbnailPath: thumb,
                videoUrl: isVid ? resolvedVid : "",
                isVideo: isVid
            )
        }
    }

    private func prefetchInitialVideos() {
        let initialVideoUrls = displayedReels
            .filter { $0.isVideo && !$0.videoUrl.isEmpty }
            .prefix(2)
            .map(\.videoUrl)
        VideoCacheManager.shared.prefetch(Array(initialVideoUrls))
    }

    func onActiveReelChanged(_ activeId: Int?) {
        guard let activeId else { return }
        let list = displayedReels
        guard let currentIndex = list.firstIndex(where: { $0.id == activeId }) else { return }
        recordReelView(list[currentIndex])

        let nextSlice = list.dropFirst(currentIndex + 1)
            .filter { $0.isVideo && !$0.videoUrl.isEmpty }
            .prefix(2)
            .map(\.videoUrl)
        if !nextSlice.isEmpty {
            VideoCacheManager.shared.prefetch(Array(nextSlice))
        }

        Task {
            await loadNextPageIfNeeded(currentActiveId: activeId)
        }
    }

    func recordReelView(_ reel: BeautyReelItem) {
        guard !viewedReelIds.contains(reel.id) else { return }
        viewedReelIds.insert(reel.id)
        let rid = reel.id
        Task {
            _ = try? await api.post("/reels/\(rid)/view", [:])
        }
    }

    func toggleLike(_ reel: BeautyReelItem, forceLike: Bool = false) {
        guard SessionStore.shared.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return
        }
        mutateReel(id: reel.id) { item in
            if forceLike && item.isLiked { return }
            item.isLiked.toggle()
            item.likesCount = max(0, item.likesCount + (item.isLiked ? 1 : -1))
        }
        let id = reel.id
        Task {
            _ = try? await api.post("/reels/\(id)/like", [:])
        }
    }

    func toggleSave(_ reel: BeautyReelItem) {
        guard SessionStore.shared.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return
        }
        mutateReel(id: reel.id) { item in
            item.isSaved.toggle()
        }
        let id = reel.id
        Task {
            _ = try? await api.post("/reels/\(id)/save", [:])
        }
    }

    func toggleFollow(_ reel: BeautyReelItem) {
        guard SessionStore.shared.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return
        }
        guard reel.authorId > 0 else { return }
        let uid = reel.authorId
        let previousStates = reels.filter { $0.authorId == uid }.map { ($0.id, $0.isFollowing) }
        for idx in reels.indices where reels[idx].authorId == uid {
            reels[idx].isFollowing.toggle()
        }
        Task {
            do {
                if let _ = try? await api.post("/v1/users/\(uid)/follow", [:]) {
                    return
                }
                _ = try await api.post("/experts/\(uid)/follow", [:])
            } catch {
                // Rollback on failure
                for (rid, prev) in previousStates {
                    mutateReel(id: rid) { $0.isFollowing = prev }
                }
            }
        }
    }

    /// Sends virtual gift with `gift_key` payload parity (or complimentary appreciation when `!AppConfig.APPLE_SDK_ENABLED`).
    func sendGift(for reel: BeautyReelItem, giftKey: String, giftTitle: String, amountAed: Double) {
        guard SessionStore.shared.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return
        }
        let rid = reel.id
        let isComplimentary = !AppConfig.APPLE_SDK_ENABLED || amountAed <= 0
        var payload: [String: Any] = [
            "gift_key": giftKey,
            "gift_code": giftKey,
            "gift_type": giftKey,
            "amount": isComplimentary ? 0 : amountAed
        ]
        if isComplimentary {
            payload["complimentary"] = true
            payload["is_complimentary"] = true
            payload["reaction"] = giftTitle
        }
        Task {
            do {
                do {
                    _ = try await api.post("/discover/reels/\(rid)/gift", payload)
                } catch {
                    do {
                        _ = try await api.post("/reels/\(rid)/gift", payload)
                    } catch {
                        if isComplimentary {
                            _ = try await api.post("/reels/\(rid)/like", [:])
                        } else {
                            throw error
                        }
                    }
                }
                if isComplimentary {
                    showToast("Sent \(giftTitle) to \(reel.authorName)!")
                } else {
                    showToast("🎁 Sent \(giftTitle) (AED \(Int(amountAed))) to \(reel.authorName)!")
                    await AppEnvironment.shared.wallet.fetchBalance()
                }
            } catch {
                let msg = isComplimentary
                    ? "Sent \(giftTitle) to \(reel.authorName)!"
                    : ((error as? ApiError)?.message ?? "Insufficient wallet balance — tap Recharge Coins & Wallet.")
                showToast(msg)
            }
        }
    }

    func resolveDirectChatUuid(authorId: Int) async -> String {
        guard authorId > 0 else { return "" }
        if let res = try? await api.post("/messenger/open-user", ["user_id": authorId]) {
            let conv = res.json("conversation").raw != nil ? res.json("conversation") : (res.json("data").raw != nil ? res.json("data") : res)
            let uuid = conv.string("uuid", default: conv.string("id"))
            if !uuid.isEmpty { return uuid }
        }
        if let res = try? await api.post("/messenger/open", ["staff_user_id": authorId, "user_id": authorId]) {
            let conv = res.json("conversation").raw != nil ? res.json("conversation") : res
            let uuid = conv.string("uuid", default: conv.string("id"))
            if !uuid.isEmpty { return uuid }
        }
        return ""
    }

    func reportReel(_ reel: BeautyReelItem, reason: String, details: String) async {
        do {
            _ = try await api.post("/discover/reels/\(reel.id)/report", [
                "reason": reason,
                "details": details
            ])
            showToast("Report submitted. Thank you for keeping Lipslay safe.")
        } catch {
            showToast((error as? ApiError)?.message ?? "Could not submit report. Please try again.")
        }
    }

    func blockCreator(_ reel: BeautyReelItem) async {
        if reel.authorId > 0 {
            let wasBlocked = blockedUserIds.contains(reel.authorId)
            blockedUserIds.insert(reel.authorId)
            do {
                _ = try await api.post("/discover/users/\(reel.authorId)/block", [:])
                showToast("Blocked \(reel.authorName). Their content is hidden.")
            } catch {
                if !wasBlocked {
                    blockedUserIds.remove(reel.authorId)
                }
                showToast((error as? ApiError)?.message ?? "Could not block creator. Please try again.")
            }
        } else {
            reels.removeAll { $0.id == reel.id }
            showToast("Blocked \(reel.authorName). Their content is hidden.")
        }
    }

    func openComments(for reel: BeautyReelItem) {
        activeReelForComments = reel
        comments = []
        Task {
            if let root = try? await api.get("/reels/\(reel.id)/comments") {
                let arr = root.jsonArray("comments").isEmpty ? root.jsonArray("data") : root.jsonArray("comments")
                let parsed = arr.enumerated().map { idx, c in
                    let u = c.json("user")
                    return ReelCommentRow(
                        id: c.int("id", default: 10 + idx),
                        userId: c.int("user_id", default: u.int("id", default: 0)),
                        userName: [c.string("user_name"), u.string("name")].first(where: { !$0.isEmpty }) ?? "Lipslay Member",
                        userAvatar: MediaURL.resolve(c.string("user_avatar", default: u.string("avatar"))),
                        text: c.string("body").isEmpty ? c.string("comment") : c.string("body"),
                        timeAgo: c.string("created_at_human", default: c.string("created_at", default: "Just now"))
                    )
                }
                comments = parsed.filter { $0.userId == 0 || !self.blockedUserIds.contains($0.userId) }
            }
        }
    }

    func postComment() async {
        guard SessionStore.shared.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return
        }
        let text = newCommentText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let reel = activeReelForComments else { return }
        if CustomerReelMediaHelper.containsProhibitedAdultText(text) {
            showToast("Comment contains prohibited adult/explicit terms.")
            return
        }
        isPostingComment = true
        defer { isPostingComment = false }

        let myName = SessionStore.shared.name.isEmpty ? "You" : SessionStore.shared.name
        let tempId = Int.random(in: 10_000...99_999)
        comments.insert(
            ReelCommentRow(
                id: tempId,
                userId: SessionStore.shared.userId,
                userName: myName,
                userAvatar: MediaURL.resolve(SessionStore.shared.avatar),
                text: text,
                timeAgo: "Just now"
            ),
            at: 0
        )
        newCommentText = ""
        mutateReel(id: reel.id) { item in
            item.commentsCount += 1
        }
        do {
            _ = try await api.post("/reels/\(reel.id)/comments", [
                "body": text,
                "comment": text
            ])
        } catch {
            comments.removeAll { $0.id == tempId }
            mutateReel(id: reel.id) { item in
                item.commentsCount = max(0, item.commentsCount - 1)
            }
            if newCommentText.isEmpty {
                newCommentText = text
            }
            showToast((error as? ApiError)?.message ?? "Could not post comment. Please try again.")
        }
    }

    func reportComment(_ comment: ReelCommentRow) async {
        guard let reel = activeReelForComments else { return }
        let prevComments = comments
        comments.removeAll { $0.id == comment.id }
        mutateReel(id: reel.id) { item in
            item.commentsCount = max(0, item.commentsCount - 1)
        }
        do {
            _ = try await api.post("/discover/reels/\(reel.id)/report", [
                "target_type": "reel_comment",
                "target_id": comment.id,
                "comment_id": comment.id,
                "reason": "inappropriate_comment"
            ])
            showToast("Comment reported and hidden.")
        } catch {
            comments = prevComments
            mutateReel(id: reel.id) { item in
                item.commentsCount += 1
            }
            showToast((error as? ApiError)?.message ?? "Could not report comment. Please try again.")
        }
    }

    func blockCommentAuthor(_ comment: ReelCommentRow) async {
        if comment.userId > 0 {
            let wasBlocked = blockedUserIds.contains(comment.userId)
            let prevComments = comments
            blockedUserIds.insert(comment.userId)
            comments.removeAll { $0.userId == comment.userId }
            do {
                _ = try await api.post("/discover/users/\(comment.userId)/block", [:])
                showToast("Blocked \(comment.userName). Their comments are hidden.")
            } catch {
                if !wasBlocked {
                    blockedUserIds.remove(comment.userId)
                }
                comments = prevComments
                showToast((error as? ApiError)?.message ?? "Could not block user. Please try again.")
            }
        } else {
            comments.removeAll { $0.userName == comment.userName }
            showToast("Blocked \(comment.userName). Their comments are hidden.")
        }
    }

    func showToast(_ message: String) {
        giftToastBanner = message
        Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if self.giftToastBanner == message {
                self.giftToastBanner = nil
            }
        }
    }

    func mutateReel(id: Int, transform: (inout BeautyReelItem) -> Void) {
        if let idx = reels.firstIndex(where: { $0.id == id }) {
            transform(&reels[idx])
        }
        if let mIdx = myStudioReels.firstIndex(where: { $0.id == id }) {
            transform(&myStudioReels[mIdx])
        }
    }
}

// MARK: - Main TikTok-Style Vertical Paging Reels Feed (`For You | Following`, `★ Experts / ✨ Community`, `✨ HD`, 3-Player Pool)

struct ReelsView: View {
    var embeddedInMainTab: Bool = false

    @Environment(\.dismiss) private var dismiss
    @StateObject private var vm = ReelsViewModel()
    @StateObject private var pool = ReelPlayerPool()
    @ObservedObject private var callCenter = CallCenter.shared
    @Environment(\.scenePhase) private var scenePhase

    @State private var activeReelId: Int?
    @State private var isTabVisible = false
    @State private var showBookingWizard = false
    @State private var showLiveSimulcastSheet = false
    @State private var showSearchSheet = false
    @State private var expertSheetTarget: LipslayJSON?

    private var shouldSuspendPlayback: Bool {
        !isTabVisible
            || scenePhase != .active
            || callCenter.incomingSession != nil
            || callCenter.activeSession != nil
            || vm.activeReelForComments != nil
            || vm.activeReelForShare != nil
            || vm.activeReelForGift != nil
            || vm.activeReelForSafety != nil
            || vm.activeCreatorProfileReel != nil
            || vm.showCameraStudio
            || vm.showCreatorStudioManager
            || showBookingWizard
            || showLiveSimulcastSheet
            || showSearchSheet
            || expertSheetTarget != nil
    }

    var body: some View {
        GeometryReader { outerGeo in
            let bottomClearance: CGFloat = embeddedInMainTab
                ? max(outerGeo.safeAreaInsets.bottom + 14, 116)
                : max(outerGeo.safeAreaInsets.bottom + 16, 36)

            ZStack(alignment: .top) {
                Color.black.ignoresSafeArea()

                if vm.isLoading && vm.displayedReels.isEmpty {
                    VStack(spacing: 12) {
                        Spacer()
                        ProgressView().tint(.white)
                        Text("Loading Lipslay Reels…")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.7))
                        Spacer()
                    }
                } else if vm.displayedReels.isEmpty {
                    VStack(spacing: 16) {
                        Spacer()
                        Image(systemName: vm.audienceFilter == .saved ? "bookmark.slash" : "sparkles.tv")
                            .font(.system(size: 52))
                            .foregroundColor(.white.opacity(0.5))
                        Text(vm.audienceFilter == .saved ? "No Saved Reels Yet" : "No Reels Found")
                            .font(.titleMedium)
                            .foregroundColor(.white)
                        Text(vm.feedTab == .following
                             ? "Follow verified UAE specialists & creators to see their latest transformations here."
                             : "Tap + Create to film or upload a beauty transformation.")
                            .font(.bodySmall)
                            .foregroundColor(.white.opacity(0.7))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 40)
                        Button {
                            guard SessionStore.shared.isLoggedIn else {
                                DeepLinks.loginGate.stash(true)
                                return
                            }
                            vm.showCameraStudio = true
                        } label: {
                            Label("Create Reel", systemImage: "plus.circle.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 12)
                                .background(LipslayPalette.coral)
                                .clipShape(Capsule())
                        }
                        Spacer()
                    }
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 0) {
                            ForEach(vm.displayedReels) { reel in
                                ReelFullScreenPageView(
                                    reel: reel,
                                    pool: pool,
                                    isActive: (activeReelId ?? vm.displayedReels.first?.id) == reel.id,
                                    bottomClearance: bottomClearance,
                                    onOpenCreatorProfile: {
                                        vm.activeCreatorProfileReel = reel
                                    },
                                    onLike: { force in vm.toggleLike(reel, forceLike: force) },
                                    onSave: { vm.toggleSave(reel) },
                                    onFollow: { vm.toggleFollow(reel) },
                                    onComments: { vm.openComments(for: reel) },
                                    onShare: { vm.activeReelForShare = reel },
                                    onGift: {
                                        guard SessionStore.shared.isLoggedIn else {
                                            DeepLinks.loginGate.stash(true)
                                            return
                                        }
                                        vm.activeReelForGift = reel
                                    },
                                    onMoreSafety: { vm.activeReelForSafety = reel },
                                    onBookNow: {
                                        handleBookNow(for: reel)
                                    },
                                    onChat: {
                                        handleDirectChat(for: reel)
                                    }
                                )
                                .containerRelativeFrame([.horizontal, .vertical])
                                .id(reel.id)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.paging)
                    .scrollPosition(id: $activeReelId)
                    .ignoresSafeArea()
                }

                topOverlayBar
            }
        }
        .onAppear {
            isTabVisible = true
            syncPoolPlayback()
            if let link = DeepLinks.reel.consume(), link.reelId > 0 {
                activeReelId = link.reelId
            }
        }
        .onDisappear {
            isTabVisible = false
            pool.pauseAll()
        }
        .onReceive(DeepLinks.reel.$tick) { _ in
            if let link = DeepLinks.reel.consume(), link.reelId > 0 {
                activeReelId = link.reelId
                syncPoolPlayback()
            }
        }
        .onChange(of: shouldSuspendPlayback) { _, suspended in
            pool.setSuspended(suspended, isMuted: vm.isMuted)
        }
        .onChange(of: activeReelId) { _, newId in
            vm.onActiveReelChanged(newId)
            syncPoolPlayback()
        }
        .onChange(of: vm.feedTab) { _, _ in
            Task {
                await vm.loadReels(forceRefresh: true)
                activeReelId = vm.displayedReels.first?.id
                syncPoolPlayback()
            }
        }
        .onChange(of: vm.audienceFilter) { _, _ in
            activeReelId = vm.displayedReels.first?.id
            syncPoolPlayback()
        }
        .onChange(of: vm.isMuted) { _, muted in
            pool.updateMuteAndBitrate(isMuted: muted, isHD: vm.isHDQuality)
        }
        .onChange(of: vm.isHDQuality) { _, hd in
            pool.updateMuteAndBitrate(isMuted: vm.isMuted, isHD: hd)
        }
        .task {
            await vm.loadReels()
            if activeReelId == nil {
                activeReelId = vm.displayedReels.first?.id
            }
            vm.onActiveReelChanged(activeReelId)
            syncPoolPlayback()
        }
        .sheet(item: $vm.activeReelForComments) { _ in
            commentsSheet
        }
        .sheet(item: $vm.activeReelForShare) { reel in
            ReelShareSheet(
                reel: reel,
                onRemix: {
                    vm.activeReelForShare = nil
                    vm.showCameraStudio = true
                    vm.showToast("🎬 Duet / Split-Screen Remix Studio ready!")
                },
                onToast: { toast in
                    vm.showToast(toast)
                }
            )
        }
        .sheet(item: $vm.activeReelForGift) { reel in
            ReelGiftPickerSheet(reel: reel) { giftKey, title, amount in
                vm.sendGift(for: reel, giftKey: giftKey, giftTitle: title, amountAed: amount)
            }
        }
        .sheet(item: $vm.activeReelForSafety) { reel in
            ReelSafetyReportSheet(
                reel: reel,
                onReport: { reason, details in
                    Task { await vm.reportReel(reel, reason: reason, details: details) }
                },
                onBlock: {
                    Task { await vm.blockCreator(reel) }
                }
            )
        }
        .sheet(item: $vm.activeCreatorProfileReel) { reel in
            CreatorPublicProfileSheet(
                seedReel: reel,
                onBookCreator: {
                    vm.activeCreatorProfileReel = nil
                    handleBookNow(for: reel)
                },
                onChatCreator: {
                    vm.activeCreatorProfileReel = nil
                    handleDirectChat(for: reel)
                }
            )
        }
        .sheet(isPresented: $vm.showCreatorStudioManager) {
            MyVideosCreatorStudioSheet(vm: vm)
        }
        .sheet(isPresented: $showBookingWizard) {
            BookingWizardView()
        }
        .sheet(isPresented: $showLiveSimulcastSheet) {
            LiveSimulcastHubSheet()
        }
        .sheet(isPresented: $showSearchSheet) {
            CustomerReelsSearchSheet(
                isHDQuality: vm.isHDQuality,
                onSelectReel: { selectedReel in
                    if !vm.reels.contains(where: { $0.id == selectedReel.id }) {
                        vm.reels.insert(selectedReel, at: 0)
                    }
                    vm.feedTab = .forYou
                    vm.audienceFilter = .all
                    activeReelId = selectedReel.id
                    showSearchSheet = false
                    syncPoolPlayback()
                },
                onSelectCreator: { creatorReel in
                    showSearchSheet = false
                    vm.activeCreatorProfileReel = creatorReel
                }
            )
        }
        .sheet(
            item: Binding(
                get: { expertSheetTarget.map { IdentifiableJSON(json: $0) } },
                set: { if $0 == nil { expertSheetTarget = nil } }
            )
        ) { wrapper in
            NavigationStack {
                ExpertProfileView(expertSummary: wrapper.json)
            }
        }
        .fullScreenCover(isPresented: $vm.showCameraStudio) {
            CustomerCameraAndReelStudioSheet {
                Task { await vm.loadReels(forceRefresh: true) }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .preferredColorScheme(.dark)
    }

    private func syncPoolPlayback() {
        let resolvedActive = activeReelId ?? vm.displayedReels.first?.id
        pool.updateWindow(
            reels: vm.displayedReels,
            activeId: resolvedActive,
            isMuted: vm.isMuted,
            isHD: vm.isHDQuality,
            suspended: shouldSuspendPlayback
        )
    }

    /// `"⚡ Book Now"` routes directly to the linked service or creator's specialist menu!
    private func handleBookNow(for reel: BeautyReelItem) {
        if reel.serviceId > 0 {
            BookingDraftStore.shared.add(
                service: LipslayJSON([
                    "id": reel.serviceId,
                    "name": reel.serviceTag.isEmpty ? "Creator Signature Service" : reel.serviceTag,
                    "price": reel.servicePrice > 0 ? reel.servicePrice : 149.0
                ]),
                expertId: reel.authorId > 0 ? reel.authorId : nil,
                expertName: reel.authorName
            )
            showBookingWizard = true
        } else if reel.authorId > 0 {
            expertSheetTarget = LipslayJSON([
                "id": reel.authorId,
                "user_id": reel.authorId,
                "name": reel.authorName,
                "avatar": reel.authorAvatar,
                "role": reel.authorRole
            ])
        } else {
            DeepLinks.experts.stash(ExpertsDeepLink(query: "", categorySlug: ""))
        }
    }

    private func handleDirectChat(for reel: BeautyReelItem) {
        guard SessionStore.shared.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return
        }
        let targetAuthorId = reel.authorId
        Task {
            let uuid = await vm.resolveDirectChatUuid(authorId: targetAuthorId)
            DeepLinks.tabSelection.stash(0)
            if !uuid.isEmpty {
                DeepLinks.chat.stash(ChatDeepLink(chatUuid: uuid))
            }
        }
    }

    private var topOverlayBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                if !embeddedInMainTab {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 30, height: 30)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Circle())
                    }
                    .accessibilityLabel("Close Reels")
                }

                // `For You | Following` Top Tabs
                HStack(spacing: 4) {
                    ForEach(ReelsFeedTab.allCases) { tab in
                        let selected = vm.feedTab == tab
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                vm.feedTab = tab
                            }
                        } label: {
                            Text(tab.rawValue)
                                .font(.system(size: 12, weight: selected ? .heavy : .semibold))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundColor(selected ? .white : .white.opacity(0.75))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(selected ? LipslayPalette.coral : Color.clear)
                                .clipShape(Capsule())
                        }
                    }
                }
                .padding(3)
                .background(Color.black.opacity(0.48))
                .clipShape(Capsule())
                .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 4)

                // Universal Reels Search Button
                Button {
                    showSearchSheet = true
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 30, height: 30)
                        .background(Color.black.opacity(0.48))
                        .clipShape(Circle())
                }
                .accessibilityLabel("Search Reels")

                // `📡 Live` Simulcast Studio Button
                Button {
                    guard SessionStore.shared.isLoggedIn else {
                        DeepLinks.loginGate.stash(true)
                        return
                    }
                    showLiveSimulcastSheet = true
                } label: {
                    Text("📡 Live")
                        .font(.system(size: 11, weight: .heavy))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color(hex: 0xDC2626))
                        .clipShape(Capsule())
                }

                // Create / Upload Button
                Button {
                    guard SessionStore.shared.isLoggedIn else {
                        DeepLinks.loginGate.stash(true)
                        return
                    }
                    vm.showCameraStudio = true
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus")
                        Text("Create")
                    }
                    .font(.system(size: 11, weight: .heavy))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(LipslayPalette.coral)
                    .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 12)

            // `All | ★ Experts | ✨ Community | Saved` + `✨ HD | Mute | Studio` Strip
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(ReelsAudienceFilter.allCases) { f in
                        let active = vm.audienceFilter == f
                        Button {
                            vm.audienceFilter = f
                        } label: {
                            Text(f.rawValue)
                                .font(.system(size: 11, weight: .bold))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundColor(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 5)
                                .background(active ? LipslayPalette.coral.opacity(0.92) : Color.black.opacity(0.44))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    // `✨ HD` Quality Toggle
                    Button {
                        vm.isHDQuality.toggle()
                        vm.showToast(vm.isHDQuality ? "✨ HD Max Quality Enabled" : "Data Saver Mode Enabled")
                    } label: {
                        Text(vm.isHDQuality ? "✨ HD" : "SD")
                            .font(.system(size: 10.5, weight: .heavy))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundColor(vm.isHDQuality ? .black : .white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(vm.isHDQuality ? LipslayPalette.luxeGoldChampagne : Color.black.opacity(0.48))
                            .clipShape(Capsule())
                    }

                    // Mute Toggle
                    Button {
                        vm.isMuted.toggle()
                    } label: {
                        Image(systemName: vm.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 28, height: 28)
                            .background(Color.black.opacity(0.48))
                            .clipShape(Circle())
                    }

                    // My Videos Creator Studio Button
                    Button {
                        guard SessionStore.shared.isLoggedIn else {
                            DeepLinks.loginGate.stash(true)
                            return
                        }
                        Task { await vm.loadMyStudioReels() }
                        vm.showCreatorStudioManager = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "slider.horizontal.below.rectangle")
                            Text("Studio")
                        }
                        .font(.system(size: 11, weight: .bold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.black.opacity(0.48))
                        .clipShape(Capsule())
                    }
                }
                .padding(.horizontal, 12)
            }

            if let toast = vm.giftToastBanner {
                Text(toast)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(LipslayPalette.coral)
                    .clipShape(Capsule())
                    .transition(.opacity)
            }
        }
        .padding(.top, 8)
    }

    private var commentsSheet: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let toast = vm.giftToastBanner {
                    Text(toast)
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(LipslayPalette.coral)
                        .clipShape(Capsule())
                        .padding(.top, 8)
                }

                if vm.comments.isEmpty {
                    VStack(spacing: 10) {
                        Spacer()
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.system(size: 36))
                            .foregroundColor(LipslayPalette.mute)
                        Text("No comments yet")
                            .font(.titleSmall)
                            .foregroundColor(LipslayPalette.ink)
                        Text("Start the conversation on this beauty transformation!")
                            .font(.caption)
                            .foregroundColor(LipslayPalette.mute)
                        Spacer()
                    }
                } else {
                    List(vm.comments) { c in
                        HStack(alignment: .top, spacing: 10) {
                            LipslayAsyncImage(path: c.userAvatar)
                                .frame(width: 32, height: 32)
                                .clipShape(Circle())
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(c.userName).font(.caption.weight(.bold))
                                    Spacer()
                                    Text(c.timeAgo).font(.caption2).foregroundStyle(LipslayPalette.mute)
                                    Menu {
                                        Button {
                                            Task { await vm.reportComment(c) }
                                        } label: {
                                            Label("Report Comment", systemImage: "flag")
                                        }
                                        Button(role: .destructive) {
                                            Task { await vm.blockCommentAuthor(c) }
                                        } label: {
                                            Label("Block User", systemImage: "hand.raised")
                                        }
                                    } label: {
                                        Image(systemName: "ellipsis")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(LipslayPalette.mute)
                                            .padding(.leading, 6)
                                            .padding(.vertical, 4)
                                    }
                                }
                                Text(c.text).font(.subheadline)
                            }
                        }
                        .listRowBackground(Color.clear)
                    }
                    .listStyle(.plain)
                }

                Divider()
                HStack(spacing: 10) {
                    TextField("Add a compliment or question...", text: $vm.newCommentText)
                        .padding(11)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    Button {
                        Task { await vm.postComment() }
                    } label: {
                        if vm.isPostingComment {
                            ProgressView().scaleEffect(0.85)
                        } else {
                            Text("Post")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(LipslayPalette.coral)
                        }
                    }
                    .disabled(vm.isPostingComment)
                }
                .padding(12)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Comments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { vm.activeReelForComments = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Full-Screen Single Reel Page (Powered by Shared 3-Player `ReelPlayerPool`)

private struct ReelFullScreenPageView: View {
    let reel: BeautyReelItem
    @ObservedObject var pool: ReelPlayerPool
    let isActive: Bool
    let bottomClearance: CGFloat
    let onOpenCreatorProfile: () -> Void
    let onLike: (_ forceLike: Bool) -> Void
    let onSave: () -> Void
    let onFollow: () -> Void
    let onComments: () -> Void
    let onShare: () -> Void
    let onGift: () -> Void
    let onMoreSafety: () -> Void
    let onBookNow: () -> Void
    let onChat: () -> Void

    @State private var showBurstHeart = false
    @State private var showAutoCaptions = false
    @State private var isCaptionExpanded = false
    @State private var isTwoXSpeedActive = false
    @State private var edgeHoldTask: Task<Void, Never>? = nil

    var body: some View {
        let pooledPlayer = pool.player(for: reel.id)
        let isReady = pool.readyReelIds.contains(reel.id)

        GeometryReader { pageGeo in
        ZStack(alignment: .bottom) {
            ZStack {
                LinearGradient(
                    colors: [Color(hex: 0x1E0815), Color(hex: 0x0B0F17)],
                    startPoint: .top,
                    endPoint: .bottom
                )

                if !reel.thumbnailPath.isEmpty {
                    LipslayAsyncImage(path: reel.thumbnailPath, contentMode: .fill)
                        .frame(width: pageGeo.size.width, height: pageGeo.size.height)
                        .blur(radius: 26)
                        .opacity(0.55)
                        .clipped()

                    LipslayAsyncImage(path: reel.thumbnailPath, contentMode: .fit)
                        .frame(width: pageGeo.size.width, height: pageGeo.size.height)
                        .clipped()
                }

                if reel.isVideo, let pooledPlayer {
                    ReelLoopingVideoView(player: pooledPlayer)
                        .frame(width: pageGeo.size.width, height: pageGeo.size.height)
                        .clipped()
                        .opacity(isReady ? 1.0 : 0.02)
                }

                if isActive && pool.isPausedManually {
                    Image(systemName: "play.fill")
                        .font(.system(size: 54))
                        .foregroundColor(.white.opacity(0.82))
                        .shadow(radius: 10)
                }

                if showBurstHeart {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 92))
                        .foregroundStyle(LipslayPalette.coral)
                        .shadow(color: .black.opacity(0.35), radius: 12)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                onLike(true)
                withAnimation(.spring(response: 0.28, dampingFraction: 0.6)) {
                    showBurstHeart = true
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                    withAnimation(.easeOut(duration: 0.2)) {
                        showBurstHeart = false
                    }
                }
            }
            .onTapGesture(count: 1) {
                pool.toggleManualPlayPause()
            }
            .overlay(alignment: .leading) {
                sideSpeedHoldZone(isLeft: true)
            }
            .overlay(alignment: .trailing) {
                sideSpeedHoldZone(isLeft: false)
            }

            if isTwoXSpeedActive {
                VStack {
                    Text("2x Speed ⏩")
                        .font(.system(size: 12, weight: .heavy))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.68))
                        .clipShape(Capsule())
                        .padding(.top, 96)
                    Spacer()
                }
                .allowsHitTesting(false)
            }

            LinearGradient(
                colors: [Color.black.opacity(0.86), Color.black.opacity(0.52), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 124)
            .frame(maxHeight: .infinity, alignment: .top)
            .allowsHitTesting(false)

            LinearGradient(
                colors: [.clear, Color.black.opacity(0.55), Color.black.opacity(0.82)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: bottomClearance + 260)
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 6) {
                            Text(reel.isExpertCreator ? "★ VERIFIED EXPERT" : "✨ COMMUNITY")
                                .font(.system(size: 9.5, weight: .heavy))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(reel.isExpertCreator ? LipslayPalette.coral.opacity(0.85) : Color.white.opacity(0.22))
                                .clipShape(Capsule())

                            if !reel.isVideo && !reel.audioUrl.isEmpty {
                                Text("🎵 PHOTO REEL")
                                    .font(.system(size: 9.5, weight: .heavy))
                                    .foregroundColor(.black)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(LipslayPalette.luxeGoldChampagne)
                                    .clipShape(Capsule())
                            }
                        }

                        // Creator Header (Tappable -> CreatorPublicProfileSheet) + Follow Pill
                        HStack(spacing: 8) {
                            Button(action: onOpenCreatorProfile) {
                                HStack(spacing: 8) {
                                    LipslayAsyncImage(path: reel.authorAvatar)
                                        .frame(width: 36, height: 36)
                                        .clipShape(Circle())
                                        .overlay(Circle().stroke(Color.white.opacity(0.8), lineWidth: 1.2))

                                    VStack(alignment: .leading, spacing: 1) {
                                        HStack(spacing: 4) {
                                            Text(reel.authorName)
                                                .font(.subheadline.weight(.bold))
                                                .foregroundColor(.white)
                                                .lineLimit(1)
                                            if reel.isExpertCreator {
                                                Image(systemName: "checkmark.seal.fill")
                                                    .font(.caption)
                                                    .foregroundColor(LipslayPalette.luxeGoldChampagne)
                                            }
                                        }
                                        if !reel.serviceTag.isEmpty {
                                            Text(reel.serviceTag)
                                                .font(.caption2)
                                                .foregroundColor(.white.opacity(0.85))
                                                .lineLimit(1)
                                        }
                                    }
                                }
                            }
                            .buttonStyle(.plain)

                            Button(action: onFollow) {
                                Text(reel.isFollowing ? "✓ Following" : "+ Follow")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(reel.isFollowing ? Color.white.opacity(0.22) : LipslayPalette.coral)
                                    .clipShape(Capsule())
                            }
                        }

                        if !reel.caption.isEmpty && showAutoCaptions {
                            Text("CC: \(reel.caption)")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.black.opacity(0.75))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        } else if !reel.caption.isEmpty {
                            let needsTruncate = reel.caption.count > 95
                            if !isCaptionExpanded && needsTruncate {
                                let trimmed = String(reel.caption.prefix(95))
                                    .trimmingCharacters(in: CharacterSet(charactersIn: " .…"))
                                Button {
                                    withAnimation(.easeInOut(duration: 0.2)) { isCaptionExpanded = true }
                                } label: {
                                    (Text(trimmed)
                                        .font(.caption)
                                        .foregroundColor(.white.opacity(0.95))
                                    + Text("… more")
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(.white))
                                    .multilineTextAlignment(.leading)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(reel.caption). Tap to expand caption")
                            } else {
                                Button {
                                    if needsTruncate {
                                        withAnimation(.easeInOut(duration: 0.2)) { isCaptionExpanded = false }
                                    }
                                } label: {
                                    (Text(reel.caption)
                                        .font(.caption)
                                        .foregroundColor(.white.opacity(0.95))
                                    + Text(needsTruncate ? " less" : "")
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(.white.opacity(0.85)))
                                    .multilineTextAlignment(.leading)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        HStack(spacing: 6) {
                            Image(systemName: "music.note")
                                .font(.caption2)
                                .foregroundColor(LipslayPalette.luxeGoldChampagne)
                            Text(reel.musicTitle)
                                .font(.caption2)
                                .foregroundColor(.white.opacity(0.85))
                                .lineLimit(1)
                        }

                        // Horizontally scrolling CTA pill row with 74pt trailing clearance for right action rail
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                if reel.isExpertCreator || reel.serviceId > 0 {
                                    Button(action: onBookNow) {
                                        Text("Book Service")
                                            .font(.system(size: 11.5, weight: .heavy))
                                            .foregroundColor(.white)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .background(LipslayPalette.coral)
                                            .clipShape(Capsule())
                                    }
                                }
                                Button(action: onChat) {
                                    Text("Chat")
                                        .font(.system(size: 11.5, weight: .bold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(Color.white.opacity(0.20))
                                        .clipShape(Capsule())
                                }
                                Button {
                                    showAutoCaptions.toggle()
                                } label: {
                                    Text("CC")
                                        .font(.system(size: 11.5, weight: .heavy))
                                        .foregroundColor(showAutoCaptions ? LipslayPalette.atelierOnGold : .white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(showAutoCaptions ? LipslayPalette.luxeGoldChampagne : Color.white.opacity(0.20))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(showAutoCaptions ? "Hide captions" : "Show captions")
                                Button(action: onGift) {
                                    Text(AppConfig.APPLE_SDK_ENABLED ? "Gift" : "Appreciate")
                                        .font(.system(size: 11.5, weight: .bold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(Color.white.opacity(0.20))
                                        .clipShape(Capsule())
                                }
                            }
                            .padding(.trailing, 74)
                        }
                    }
                    .shadow(color: .black.opacity(0.75), radius: 3, y: 1)

                    Spacer(minLength: 4)

                    // Right Action Rail
                    VStack(spacing: 14) {
                        railButton(
                            icon: reel.isLiked ? "heart.fill" : "heart",
                            tint: reel.isLiked ? LipslayPalette.coral : .white,
                            label: "\(reel.likesCount)"
                        ) {
                            onLike(false)
                        }

                        railButton(
                            icon: "bubble.right.fill",
                            tint: .white,
                            label: "\(reel.commentsCount)",
                            action: onComments
                        )

                        railButton(
                            icon: reel.isSaved ? "bookmark.fill" : "bookmark",
                            tint: reel.isSaved ? LipslayPalette.luxeGoldChampagne : .white,
                            label: "Save",
                            action: onSave
                        )

                        railButton(
                            icon: "paperplane.fill",
                            tint: .white,
                            label: "Share",
                            action: onShare
                        )

                        railButton(
                            icon: "ellipsis",
                            tint: .white,
                            label: "More",
                            action: onMoreSafety
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, (reel.isVideo && isActive) ? 0 : bottomClearance)

                if reel.isVideo && isActive {
                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(Color.white.opacity(0.25))
                            .frame(width: pageGeo.size.width, height: 2.5)
                        Rectangle()
                            .fill(LipslayPalette.coral)
                            .frame(width: pageGeo.size.width * CGFloat(min(1.0, max(0.0, pool.activeProgress))), height: 2.5)
                    }
                    .frame(width: pageGeo.size.width, height: 2.5)
                    .padding(.bottom, bottomClearance)
                }
            }
            .frame(width: pageGeo.size.width)
        }
        .frame(width: pageGeo.size.width, height: pageGeo.size.height)
        .clipped()
        }
    }

    private func sideSpeedHoldZone(isLeft: Bool) -> some View {
        Color.clear
            .frame(width: 56)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard edgeHoldTask == nil, !isTwoXSpeedActive, reel.isVideo, isActive else { return }
                        edgeHoldTask = Task {
                            try? await Task.sleep(nanoseconds: 180_000_000)
                            guard !Task.isCancelled else { return }
                            await MainActor.run {
                                isTwoXSpeedActive = true
                                pool.setActivePlaybackRate(2.0)
                            }
                        }
                    }
                    .onEnded { _ in
                        edgeHoldTask?.cancel()
                        edgeHoldTask = nil
                        if isTwoXSpeedActive {
                            isTwoXSpeedActive = false
                            pool.setActivePlaybackRate(1.0)
                        }
                    }
            )
    }

    private func railButton(icon: String, tint: Color, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundColor(tint)
                    .frame(width: 42, height: 42)
                    .background(Color.black.opacity(0.45))
                    .clipShape(Circle())
                Text(label)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(.white)
            }
        }
    }
}

// MARK: - Creator Public Profile Sheet (`CreatorPublicProfileSheet` Parity)

struct CreatorPublicProfileSheet: View {
    let seedReel: BeautyReelItem
    let onBookCreator: () -> Void
    let onChatCreator: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var creatorReels: [BeautyReelItem] = []
    @State private var followersCount: Int = 0
    @State private var isFollowing: Bool = false
    @State private var bio: String = ""
    @State private var isLoading = true

    private let api = AppEnvironment.shared.api
    private let gridCols = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    LipslayAsyncImage(path: seedReel.authorAvatar)
                        .frame(width: 84, height: 84)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(LipslayPalette.coral, lineWidth: 2))

                    VStack(spacing: 4) {
                        HStack(spacing: 6) {
                            Text(seedReel.authorName)
                                .font(.headlineSmall)
                                .foregroundColor(LipslayPalette.ink)
                            if seedReel.isExpertCreator {
                                Image(systemName: "checkmark.seal.fill")
                                    .foregroundColor(LipslayPalette.navBlue)
                            }
                        }
                        Text(seedReel.authorRole)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(LipslayPalette.mute)
                        if !bio.isEmpty {
                            Text(bio)
                                .font(.bodySmall)
                                .foregroundColor(LipslayPalette.body)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 20)
                        }
                    }

                    HStack(spacing: 28) {
                        VStack {
                            Text("\(creatorReels.count)")
                                .font(.titleMedium)
                            Text("Reels").font(.caption2).foregroundColor(LipslayPalette.mute)
                        }
                        VStack {
                            Text("\(followersCount)")
                                .font(.titleMedium)
                            Text("Followers").font(.caption2).foregroundColor(LipslayPalette.mute)
                        }
                        VStack {
                            Text("\(creatorReels.reduce(0) { $0 + $1.likesCount })")
                                .font(.titleMedium)
                            Text("Likes").font(.caption2).foregroundColor(LipslayPalette.mute)
                        }
                    }

                    HStack(spacing: 10) {
                        Button {
                            Task { await toggleCreatorFollow() }
                        } label: {
                            Text(isFollowing ? "✓ Following" : "+ Follow")
                                .font(.caption.weight(.bold))
                                .foregroundColor(isFollowing ? LipslayPalette.ink : .white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(isFollowing ? LipslayPalette.surface2 : LipslayPalette.coral)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)

                        Button(action: onChatCreator) {
                            Text("💬 Message")
                                .font(.caption.weight(.bold))
                                .foregroundColor(LipslayPalette.ink)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(LipslayPalette.surface2)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)

                        if seedReel.isExpertCreator {
                            Button(action: onBookCreator) {
                                Text("⚡ Book")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(LipslayPalette.navBlue)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)

                    if isLoading && creatorReels.isEmpty {
                        ProgressView().padding(.top, 24)
                    } else {
                        LazyVGrid(columns: gridCols, spacing: 6) {
                            ForEach(creatorReels) { item in
                                ZStack(alignment: .bottomLeading) {
                                    LipslayAsyncImage(path: item.thumbnailPath)
                                        .frame(height: 155)
                                        .frame(maxWidth: .infinity)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))

                                    HStack(spacing: 3) {
                                        Image(systemName: "play.fill")
                                            .font(.system(size: 9))
                                        Text("\(item.viewsCount)")
                                            .font(.system(size: 10, weight: .bold))
                                    }
                                    .foregroundColor(.white)
                                    .padding(6)
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                    }
                }
                .padding(.vertical, 16)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Creator Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                isFollowing = seedReel.isFollowing
                await loadCreatorProfile()
            }
        }
    }

    private func loadCreatorProfile() async {
        isLoading = true
        defer { isLoading = false }
        if seedReel.authorId > 0 {
            if let uRes = try? await api.get("/discover/creator/\(seedReel.authorId)/profile") {
                let u = uRes.json("user").raw != nil ? uRes.json("user") : (uRes.json("data").raw != nil ? uRes.json("data") : uRes)
                followersCount = u.int("followers_count", default: 0)
                isFollowing = u.bool("is_following", default: isFollowing)
                bio = u.string("bio")
            }
            if let rRes = try? await api.get("/reels?user_id=\(seedReel.authorId)&per_page=30") {
                creatorReels = ReelsViewModel.parseReels(from: rRes)
            }
        }
    }

    private func toggleCreatorFollow() async {
        guard SessionStore.shared.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return
        }
        guard seedReel.authorId > 0 else { return }
        let prev = isFollowing
        isFollowing.toggle()
        followersCount = max(0, followersCount + (isFollowing ? 1 : -1))
        do {
            _ = try await api.post("/v1/users/\(seedReel.authorId)/follow", [:])
        } catch {
            isFollowing = prev
        }
    }
}

// MARK: - My Videos Creator Studio Sheet (Edit, Visibility, Pin, Delete, Service-Link, Promote, Gift-Exchange)

struct MyVideosCreatorStudioSheet: View {
    @ObservedObject var vm: ReelsViewModel
    @ObservedObject private var wallet = AppEnvironment.shared.wallet
    @Environment(\.dismiss) private var dismiss

    @State private var editingReel: BeautyReelItem?
    @State private var editCaption: String = ""
    @State private var editServiceTag: String = ""
    @State private var editVisibility: String = "public"
    @State private var promoteTargetReel: BeautyReelItem?
    @State private var deleteTargetReel: BeautyReelItem?
    @State private var isExchangingGifts = false
    @State private var statusBanner: String?

    private let api = AppEnvironment.shared.api

    var body: some View {
        NavigationStack {
            List {
                Section("Creator Gift Earnings & Wallet Exchange") {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Creator Gifts Earned")
                                .font(.caption)
                                .foregroundColor(LipslayPalette.mute)
                            Text("AED \(Money.format(vm.creatorGiftBalanceAed))")
                                .font(.titleMedium)
                                .foregroundColor(LipslayPalette.emerald)
                        }
                        Spacer()
                        Button {
                            Task { await exchangeGiftsToWallet() }
                        } label: {
                            Text(isExchangingGifts ? "Exchanging…" : "Exchange to Wallet")
                                .font(.caption.weight(.bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(vm.creatorGiftBalanceAed > 0 ? LipslayPalette.emerald : LipslayPalette.subtle)
                                .clipShape(Capsule())
                        }
                        .disabled(vm.creatorGiftBalanceAed <= 0 || isExchangingGifts)
                        .buttonStyle(.plain)
                    }
                }

                if let statusBanner {
                    Section {
                        Text(statusBanner)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(LipslayPalette.coral)
                    }
                }

                Section("My Uploaded Reels & Drafts (\(vm.myStudioReels.count))") {
                    if vm.myStudioReels.isEmpty {
                        Text("You haven't uploaded any reels yet. Tap + Create on the Reels feed to publish your first clip!")
                            .font(.caption)
                            .foregroundColor(LipslayPalette.mute)
                    } else {
                        ForEach(vm.myStudioReels) { reel in
                            HStack(spacing: 12) {
                                LipslayAsyncImage(path: reel.thumbnailPath)
                                    .frame(width: 56, height: 74)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 5) {
                                        if reel.isPinned {
                                            Image(systemName: "pin.fill")
                                                .font(.caption2)
                                                .foregroundColor(LipslayPalette.coral)
                                        }
                                        Text(reel.caption.isEmpty ? "Untitled Reel" : reel.caption)
                                            .font(.bodySmall.weight(.semibold))
                                            .lineLimit(2)
                                    }
                                    Text("\(reel.visibility.capitalized) • \(reel.viewsCount) views • \(reel.likesCount) likes")
                                        .font(.caption2)
                                        .foregroundColor(LipslayPalette.mute)
                                    if !reel.serviceTag.isEmpty {
                                        Text("🔗 \(reel.serviceTag)")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundColor(LipslayPalette.navBlue)
                                    }
                                }
                                Spacer()
                                Menu {
                                    Button {
                                        editCaption = reel.caption
                                        editServiceTag = reel.serviceTag
                                        editVisibility = reel.visibility
                                        editingReel = reel
                                    } label: {
                                        Label("Edit Caption, Visibility & Service Link", systemImage: "pencil")
                                    }
                                    Button {
                                        Task { await togglePin(reel) }
                                    } label: {
                                        Label(reel.isPinned ? "Unpin from Profile" : "Pin to Profile", systemImage: "pin")
                                    }
                                    if AppConfig.APPLE_SDK_ENABLED {
                                        Button {
                                            promoteTargetReel = reel
                                        } label: {
                                            Label("🚀 Promote Reel (AED 49)", systemImage: "megaphone.fill")
                                        }
                                    } else {
                                        Label("Reel promotion boosts are managed on lipslay.ae", systemImage: "info.circle")
                                    }
                                    Divider()
                                    Button(role: .destructive) {
                                        deleteTargetReel = reel
                                    } label: {
                                        Label("Delete Reel", systemImage: "trash")
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle.fill")
                                        .font(.title3)
                                        .foregroundColor(LipslayPalette.mute)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("My Creator Studio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog(
                "Delete this Reel permanently?",
                isPresented: Binding(get: { deleteTargetReel != nil }, set: { if !$0 { deleteTargetReel = nil } }),
                titleVisibility: .visible
            ) {
                Button("Delete Reel", role: .destructive) {
                    if let target = deleteTargetReel {
                        Task { await deleteReel(target) }
                    }
                }
                Button("Cancel", role: .cancel) { deleteTargetReel = nil }
            }
            .sheet(item: $editingReel) { reel in
                editReelModal(reel)
            }
            .sheet(item: $promoteTargetReel) { reel in
                if AppConfig.APPLE_SDK_ENABLED {
                    UniversalCheckoutSheet(
                        title: "Promote Reel Boost (5,000 Views)",
                        subtitle: reel.caption.isEmpty ? "UAE Featured Discovery Boost" : reel.caption,
                        totalAmount: 49.0,
                        currency: wallet.currency,
                        purpose: "reel_promote",
                        allowWalletDirect: true,
                        onSuccess: { completion in
                            Task {
                                do {
                                    _ = try await api.post("/reels/\(reel.id)/promote", [
                                        "payment_method": completion.backendPaymentMethod,
                                        "payment_intent_id": completion.paymentIntentId ?? "",
                                        "amount": 49.0
                                    ])
                                    statusBanner = "🚀 Reel boost activated across UAE For You feed!"
                                    await wallet.fetchBalance()
                                } catch {
                                    statusBanner = (error as? ApiError)?.message ?? error.localizedDescription
                                }
                            }
                        }
                    )
                } else {
                    NavigationStack {
                        VStack(spacing: 16) {
                            Image(systemName: "megaphone.fill")
                                .font(.system(size: 40))
                                .foregroundColor(LipslayPalette.coral)
                            Text("Reel promotion boosts are managed on lipslay.ae")
                                .font(.bodyMedium.weight(.semibold))
                                .foregroundColor(LipslayPalette.ink)
                                .multilineTextAlignment(.center)
                        }
                        .padding(24)
                        .navigationTitle("Reel Promotion")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("Done") { promoteTargetReel = nil }
                            }
                        }
                    }
                    .presentationDetents([.medium])
                }
            }
            .task {
                await vm.loadMyStudioReels()
            }
        }
    }

    private func editReelModal(_ reel: BeautyReelItem) -> some View {
        NavigationStack {
            Form {
                Section("Caption") {
                    TextField("Caption", text: $editCaption, axis: .vertical)
                        .lineLimit(2...5)
                }
                Section("Link Bookable Service Tag") {
                    TextField("e.g. Russian Manicure • AED 160", text: $editServiceTag)
                }
                Section("Visibility") {
                    Picker("Visibility", selection: $editVisibility) {
                        Text("Public").tag("public")
                        Text("Followers Only").tag("followers")
                        Text("Private").tag("private")
                        Text("Draft").tag("draft")
                    }
                }
            }
            .navigationTitle("Edit Reel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { editingReel = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task { await saveEditedReel(reel) }
                    }
                }
            }
        }
    }

    private func saveEditedReel(_ reel: BeautyReelItem) async {
        if CustomerReelMediaHelper.containsProhibitedAdultText("\(editCaption) \(editServiceTag)") {
            statusBanner = "Prohibited adult/explicit terms are not permitted."
            return
        }
        let body: [String: Any] = [
            "caption": editCaption,
            "service_tag": editServiceTag,
            "visibility": editVisibility
        ]
        do {
            do {
                _ = try await api.patch("/reels/\(reel.id)", body)
            } catch {
                _ = try await api.post("/reels/\(reel.id)/update", body)
            }
            vm.mutateReel(id: reel.id) { item in
                item.caption = editCaption
                item.serviceTag = editServiceTag
                item.visibility = editVisibility
                item.isDraft = (editVisibility == "draft")
            }
            editingReel = nil
            statusBanner = "Reel updated!"
        } catch {
            editingReel = nil
            statusBanner = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    private func togglePin(_ reel: BeautyReelItem) async {
        let prev = reel.isPinned
        let next = !prev
        vm.mutateReel(id: reel.id) { $0.isPinned = next }
        do {
            _ = try await api.post("/reels/\(reel.id)/pin", ["pinned": next])
            statusBanner = next ? "Pinned to top of your profile!" : "Unpinned reel."
        } catch {
            vm.mutateReel(id: reel.id) { $0.isPinned = prev }
            statusBanner = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    private func deleteReel(_ reel: BeautyReelItem) async {
        do {
            _ = try await api.delete("/reels/\(reel.id)")
            vm.myStudioReels.removeAll { $0.id == reel.id }
            vm.reels.removeAll { $0.id == reel.id }
            deleteTargetReel = nil
            statusBanner = "Reel deleted."
        } catch {
            deleteTargetReel = nil
            statusBanner = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    private func exchangeGiftsToWallet() async {
        isExchangingGifts = true
        defer { isExchangingGifts = false }
        var giftIds = vm.exchangeableGiftIds
        if giftIds.isEmpty, let listRes = try? await api.get("/discover/gifts") {
            let arr = !listRes.jsonArray("gifts").isEmpty ? listRes.jsonArray("gifts") : listRes.jsonArray("data")
            giftIds = arr.map { $0.int("id") }.filter { $0 > 0 }
        }
        var exchanged = false
        if !giftIds.isEmpty {
            for gid in giftIds {
                if (try? await api.post("/discover/gifts/\(gid)/exchange", [:])) != nil {
                    exchanged = true
                }
            }
        } else {
            exchanged = (try? await api.post("/discover/gifts/0/exchange", ["amount": vm.creatorGiftBalanceAed])) != nil
        }
        if exchanged {
            vm.exchangeableGiftIds = []
            vm.creatorGiftBalanceAed = 0
            await wallet.fetchBalance()
            statusBanner = "Creator gifts credited to your Lipslay Wallet!"
        } else {
            statusBanner = "Unable to exchange gifts right now."
        }
    }
}

// MARK: - Share Sheet

private struct ReelShareSheet: View {
    let reel: BeautyReelItem
    var onRemix: (() -> Void)? = nil
    let onToast: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var conversations: [LipslayJSON] = []
    @State private var isLoadingChats = true
    @State private var sendingChatId: String?

    private let api = AppEnvironment.shared.api

    private var shareURLString: String {
        "https://lipslay.ae/reels?reel=\(reel.id)"
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("Send in Lipslay Chat")
                    .font(.titleSmall)
                    .foregroundColor(LipslayPalette.ink)

                if isLoadingChats {
                    ProgressView().frame(maxWidth: .infinity)
                } else if conversations.isEmpty {
                    Text("Sign in or start a conversation to forward Reels directly in chat.")
                        .font(.caption)
                        .foregroundColor(LipslayPalette.mute)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            ForEach(Array(conversations.prefix(12).enumerated()), id: \.offset) { _, conv in
                                let convId = conv.string("uuid").isEmpty ? "\(conv.int("id"))" : conv.string("uuid")
                                let peerName = [
                                    conv.string("peer_name"),
                                    conv.string("title"),
                                    conv.json("peer").string("name")
                                ].first(where: { !$0.isEmpty }) ?? "Chat"
                                let avatar = MediaURL.resolve(
                                    conv.string("peer_avatar", default: conv.json("peer").string("avatar"))
                                )
                                Button {
                                    Task { await sendReelToChat(conv: conv, convId: convId, peerName: peerName) }
                                } label: {
                                    VStack(spacing: 6) {
                                        ZStack {
                                            LipslayAsyncImage(path: avatar)
                                                .frame(width: 52, height: 52)
                                                .clipShape(Circle())
                                            if sendingChatId == convId {
                                                ProgressView().tint(.white)
                                            }
                                        }
                                        Text(peerName)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundColor(LipslayPalette.ink)
                                            .lineLimit(1)
                                            .frame(width: 66)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                Divider()

                HStack(spacing: 12) {
                    Button {
                        UIPasteboard.general.string = shareURLString
                        onToast("Reel link copied to clipboard!")
                        dismiss()
                    } label: {
                        Label("Copy Link", systemImage: "link")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(LipslayPalette.ink)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(LipslayPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }

                    if let onRemix {
                        Button {
                            onRemix()
                        } label: {
                            Label("Duet / Remix", systemImage: "rectangle.split.2x1.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .background(LipslayPalette.navBlue)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }

                    ShareLink(item: "\(reel.caption)\n\(shareURLString)") {
                        Label("Share Externally", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(LipslayPalette.coral)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
                Spacer()
            }
            .padding(20)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Share Reel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                await loadConversations()
            }
        }
        .presentationDetents([.medium])
    }

    private func loadConversations() async {
        isLoadingChats = true
        defer { isLoadingChats = false }
        guard SessionStore.shared.isLoggedIn else { return }
        if let root = try? await api.get("/messenger/conversations") {
            let arr = root.jsonArray("conversations").isEmpty ? root.jsonArray("data") : root.jsonArray("conversations")
            conversations = arr
        }
    }

    private func sendReelToChat(conv: LipslayJSON, convId: String, peerName: String) async {
        sendingChatId = convId
        defer { sendingChatId = nil }
        let msgBody = "🎬 Check out this Lipslay Reel by \(reel.authorName): \(shareURLString)"
        let uuid = conv.string("uuid")
        if !uuid.isEmpty {
            _ = try? await api.post("/messenger/conversations/\(uuid)/messages", [
                "body": msgBody,
                "message": msgBody
            ])
        } else {
            let numId = conv.int("id")
            _ = try? await api.post("/v1/chat/conversations/\(numId)/messages", [
                "body": msgBody,
                "message": msgBody
            ])
        }
        onToast("Sent Reel to \(peerName)!")
        dismiss()
    }
}

// MARK: - Creator Gift & `LOCK-163` Coin Recharge Sheet (`gift_key` + `UniversalCheckoutSheet` + `StripeCheckoutWebViewModal`)

private struct ReelGiftPickerSheet: View {
    let reel: BeautyReelItem
    let onSendGift: (_ giftKey: String, _ title: String, _ amountAed: Double) -> Void
    @ObservedObject private var wallet = AppEnvironment.shared.wallet
    @Environment(\.dismiss) private var dismiss

    @State private var rechargeAmount: Double?
    @State private var webCheckoutURL: URL?

    private let gifts: [(key: String, emoji: String, title: String, price: Double)] = [
        ("rose_bouquet", "🌹", "Rose Bouquet", 10),
        ("glam_crown", "👑", "Royal Glam Crown", 25),
        ("gold_spa_box", "✨", "24K Spa Box", 50),
        ("dubai_diamond", "💎", "Dubai Diamond", 100)
    ]

    private let complimentaryReactions: [(key: String, emoji: String, title: String, subtitle: String)] = [
        ("applause", "👏", "Send 👏", "Bravo! Loved this look"),
        ("heart_glow", "💖", "Send 💖", "Obsessed with this style"),
        ("sparkle_glam", "✨", "Send ✨", "Pure UAE glam perfection"),
        ("superstar", "🌟", "Send 🌟", "Top creator inspiration")
    ]

    private let rechargePacks: [Double] = [25, 50, 100, 250]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if AppConfig.APPLE_SDK_ENABLED {
                        // Live Wallet / Coin Balance Bar
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Lipslay Wallet & Gift Balance")
                                    .font(.caption)
                                    .foregroundColor(LipslayPalette.mute)
                                Text("\(wallet.currency) \(Money.format(wallet.balance))")
                                    .font(.titleMedium)
                                    .foregroundColor(LipslayPalette.emerald)
                            }
                            Spacer()
                            Button {
                                rechargeAmount = 50
                            } label: {
                                Text("+ Recharge")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(LipslayPalette.coral)
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(14)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 14))

                        // Quick Coin Recharge Chips (`LOCK-163` Live Stripe + Wallet)
                        HStack(spacing: 8) {
                            ForEach(rechargePacks, id: \.self) { pack in
                                Button {
                                    rechargeAmount = pack
                                } label: {
                                    Text("+AED \(Int(pack))")
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(LipslayPalette.ink)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(LipslayPalette.surface2)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Text("Send Gift to \(reel.authorName)")
                            .font(.headlineSmall)
                            .foregroundColor(LipslayPalette.ink)

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                            ForEach(gifts, id: \.key) { gift in
                                Button {
                                    if wallet.balance >= gift.price {
                                        onSendGift(gift.key, gift.title, gift.price)
                                        dismiss()
                                    } else {
                                        rechargeAmount = max(25, gift.price)
                                    }
                                } label: {
                                    VStack(spacing: 6) {
                                        Text(gift.emoji)
                                            .font(.system(size: 34))
                                        Text(gift.title)
                                            .font(.subheadline.weight(.bold))
                                            .foregroundColor(LipslayPalette.ink)
                                            .multilineTextAlignment(.center)
                                            .lineLimit(2)
                                        Text("Send \(gift.emoji) · AED \(Int(gift.price))")
                                            .font(.caption.weight(.heavy))
                                            .foregroundColor(LipslayPalette.coral)
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 16)
                                    .background(LipslayPalette.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else {
                        VStack(spacing: 6) {
                            Text("Appreciate \(reel.authorName)")
                                .font(.headlineSmall)
                                .foregroundColor(LipslayPalette.ink)
                            Text("Send a complimentary reaction to celebrate this creator's beauty showcase.")
                                .font(.caption)
                                .foregroundColor(LipslayPalette.mute)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.top, 4)

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                            ForEach(complimentaryReactions, id: \.key) { reaction in
                                Button {
                                    onSendGift(reaction.key, reaction.title, 0)
                                    dismiss()
                                } label: {
                                    VStack(spacing: 6) {
                                        Text(reaction.emoji)
                                            .font(.system(size: 36))
                                        Text(reaction.title)
                                            .font(.subheadline.weight(.bold))
                                            .foregroundColor(LipslayPalette.coral)
                                            .lineLimit(1)
                                        Text(reaction.subtitle)
                                            .font(.caption2)
                                            .foregroundColor(LipslayPalette.mute)
                                            .multilineTextAlignment(.center)
                                            .lineLimit(2)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 16)
                                    .padding(.horizontal, 8)
                                    .background(LipslayPalette.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(20)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle(AppConfig.APPLE_SDK_ENABLED ? "Send Creator Gift" : "Creator Appreciation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .sheet(
                isPresented: Binding(
                    get: { AppConfig.APPLE_SDK_ENABLED && rechargeAmount != nil },
                    set: { if !$0 { rechargeAmount = nil } }
                )
            ) {
                UniversalCheckoutSheet(
                    title: "Recharge Creator Coins & Wallet",
                    subtitle: "Instant Stripe 3DS credit for Lipslay Reels gifts",
                    totalAmount: rechargeAmount ?? 50,
                    currency: wallet.currency,
                    purpose: "reel_coin_recharge",
                    allowWalletDirect: false,
                    onSuccess: { _ in
                        rechargeAmount = nil
                        Task { await wallet.fetchBalance() }
                    }
                )
            }
            .sheet(
                isPresented: Binding(
                    get: { AppConfig.APPLE_SDK_ENABLED && webCheckoutURL != nil },
                    set: { if !$0 { webCheckoutURL = nil } }
                )
            ) {
                if let url = webCheckoutURL {
                    StripeCheckoutWebViewModal(url: url, onSuccess: { _ in
                        webCheckoutURL = nil
                        Task { await wallet.fetchBalance() }
                    }, onCancel: {
                        webCheckoutURL = nil
                    })
                }
            }
            .task {
                if AppConfig.APPLE_SDK_ENABLED {
                    await wallet.fetchBalance()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Safety Sheet

private struct ReelSafetyReportSheet: View {
    let reel: BeautyReelItem
    let onReport: (String, String) -> Void
    let onBlock: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var selectedReason = "Inappropriate or misleading beauty claim"
    @State private var details = ""

    private let reasons = [
        "Inappropriate or misleading beauty claim",
        "Spam or unrelated commercial content",
        "Copyright / stolen transformation media",
        "Harassment or unsafe behavior"
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Report Reel")
                        .font(.titleMedium)
                        .foregroundColor(LipslayPalette.ink)

                    ForEach(reasons, id: \.self) { reason in
                        Button {
                            selectedReason = reason
                        } label: {
                            HStack {
                                Image(systemName: selectedReason == reason ? "largecircle.fill.circle" : "circle")
                                    .foregroundColor(selectedReason == reason ? LipslayPalette.coral : LipslayPalette.mute)
                                Text(reason)
                                    .font(.bodySmall)
                                    .foregroundColor(LipslayPalette.ink)
                                Spacer()
                            }
                            .padding(12)
                            .background(LipslayPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }

                    TextField("Additional details (optional)", text: $details, axis: .vertical)
                        .lineLimit(2...4)
                        .padding(12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                    LipslayPrimaryButton(title: "Submit Report", icon: "flag.fill") {
                        onReport(selectedReason, details)
                        dismiss()
                    }

                    Divider().padding(.vertical, 6)

                    Button(role: .destructive) {
                        onBlock()
                        dismiss()
                    } label: {
                        HStack {
                            Image(systemName: "hand.raised.fill")
                            Text("Block \(reel.authorName)")
                        }
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(LipslayPalette.danger)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(LipslayPalette.danger.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(20)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Safety & Moderation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Studio Composer (720p H.264 Compression + Multipart Upload + Music Library Preview + Prohibited Adult-Text Filter)

struct CustomerCameraAndReelStudioSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onPublished: () -> Void

    @State private var caption = ""
    @State private var serviceTag = ""
    @State private var selectedLens = "✨ Clean"
    @State private var selectedDuration = "30s Reel"
    @State private var visibility = "public"

    @State private var selectedItem: PhotosPickerItem?
    @State private var capturedData: Data?
    @State private var capturedMimeType: String = "video/mp4"
    @State private var capturedFilename: String = "lipslay_reel.mp4"
    @State private var isCompressingVideo = false
    @State private var showHardwareCamera = false

    @State private var musicTracks: [ReelMusicTrack] = []
    @State private var selectedMusic: ReelMusicTrack?
    @State private var previewAudioPlayer: AVPlayer?
    @State private var previewingTrackId: String?
    @State private var showMusicPicker = false
    @State private var crossPostPlatforms: Set<String> = []
    @State private var isPublishing = false
    @State private var publishError: String?

    private let api = AppEnvironment.shared.api
    private let lenses = [
        "✨ Clean",
        "👑 Bridal Crown",
        "💎 Kirakira Stars",
        "🌸 Rose Hearts",
        "🕶️ Dubai VIP Gold",
        "🌓 Before / After"
    ]
    private let durations = ["15s Clip", "30s Reel", "1 Min (60s)"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(hex: 0x3B0764), Color(hex: 0x831843), Color(hex: 0x0F172A)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(height: 210)

                        VStack(spacing: 10) {
                            if isCompressingVideo {
                                ProgressView().tint(.white)
                                Text("Compressing to 720p H.264 MP4…")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(.white)
                            } else {
                                Image(systemName: capturedData == nil ? "video.fill.badge.plus" : "checkmark.circle.fill")
                                    .font(.system(size: 36))
                                    .foregroundColor(capturedData == nil ? .white : LipslayPalette.emerald)

                                Text(capturedData == nil
                                     ? "Film with 0.5x–3x Studio Camera or Upload"
                                     : "720p Ready (\(max(1, (capturedData?.count ?? 0) / 1024)) KB)")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(.white)
                            }

                            HStack(spacing: 10) {
                                Button {
                                    showHardwareCamera = true
                                } label: {
                                    Label("Open 0.5x–3x Camera", systemImage: "camera.aperture")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 9)
                                        .background(LipslayPalette.coral)
                                        .clipShape(Capsule())
                                }

                                PhotosPicker(selection: $selectedItem, matching: .any(of: [.videos, .images])) {
                                    Label("Gallery", systemImage: "photo.on.rectangle")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundColor(.black)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 9)
                                        .background(Color(hex: 0xFDE047))
                                        .clipShape(Capsule())
                                }
                                .onChange(of: selectedItem) { _, item in
                                    guard let item else { return }
                                    Task {
                                        if let rawData = try? await item.loadTransferable(type: Data.self) {
                                            let isVid = item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) })
                                            if isVid {
                                                isCompressingVideo = true
                                                let compressed = await ReelH264VideoCompressor.compressTo720pMP4(data: rawData, inputExtension: "mov")
                                                isCompressingVideo = false
                                                capturedData = compressed
                                                capturedMimeType = "video/mp4"
                                                capturedFilename = "reel_\(Int(Date().timeIntervalSince1970)).mp4"
                                            } else {
                                                capturedData = rawData
                                                capturedMimeType = "image/jpeg"
                                                capturedFilename = "reel_\(Int(Date().timeIntervalSince1970)).jpg"
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Music Library Picker Button (`GET /reels/music-library`)
                    Button {
                        showMusicPicker = true
                    } label: {
                        HStack {
                            Image(systemName: "music.quarternote.3")
                                .foregroundColor(LipslayPalette.coral)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(selectedMusic?.title ?? "Add Studio Soundtrack")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(LipslayPalette.ink)
                                Text(selectedMusic?.artist ?? "Browse royalty-free UAE beauty tracks")
                                    .font(.caption2)
                                    .foregroundColor(LipslayPalette.mute)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundColor(LipslayPalette.mute)
                        }
                        .padding(14)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)

                    Text("Glam Lens & Clip Length")
                        .font(.labelLarge)
                        .foregroundColor(LipslayPalette.ink)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(lenses, id: \.self) { lens in
                                Button {
                                    selectedLens = lens
                                } label: {
                                    Text(lens)
                                        .font(.system(size: 11.5, weight: .bold))
                                        .foregroundColor(selectedLens == lens ? .white : LipslayPalette.ink)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(selectedLens == lens ? LipslayPalette.coral : LipslayPalette.surface2)
                                        .clipShape(Capsule())
                                }
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        ForEach(durations, id: \.self) { dur in
                            Button {
                                selectedDuration = dur
                            } label: {
                                Text(dur)
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(selectedDuration == dur ? .white : LipslayPalette.ink)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(selectedDuration == dur ? LipslayPalette.navBlue : LipslayPalette.surface2)
                                    .clipShape(Capsule())
                            }
                        }
                    }

                    TextField("Reel Caption (e.g. Bridal Glow Transformation ✨)", text: $caption)
                        .padding(12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                    TextField("Service Tag (e.g. Russian Manicure / HydraFacial)", text: $serviceTag)
                        .padding(12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                    Picker("Visibility", selection: $visibility) {
                        Text("Public Feed").tag("public")
                        Text("📝 Draft").tag("draft")
                    }
                    .pickerStyle(.segmented)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Cross-Post to Linked Accounts (Optional)")
                            .font(.caption.weight(.bold))
                            .foregroundColor(LipslayPalette.mute)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(["tiktok_live", "instagram_live", "youtube_live", "facebook_live", "twitch_live", "kick_live"], id: \.self) { plat in
                                    let active = crossPostPlatforms.contains(plat)
                                    let label = plat.replacingOccurrences(of: "_live", with: "").capitalized
                                    Button {
                                        if active { crossPostPlatforms.remove(plat) } else { crossPostPlatforms.insert(plat) }
                                    } label: {
                                        Text(active ? "✓ \(label)" : "+ \(label)")
                                            .font(.caption2.weight(.bold))
                                            .foregroundColor(active ? .white : LipslayPalette.ink)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(active ? LipslayPalette.navBlue : LipslayPalette.surface2)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    if let err = publishError {
                        Text(err)
                            .font(.caption)
                            .foregroundColor(LipslayPalette.danger)
                    }

                    HStack(spacing: 10) {
                        Button {
                            visibility = "draft"
                            Task { await publishReel(action: "draft") }
                        } label: {
                            Text("📝 Save Draft")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(LipslayPalette.ink)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(LipslayPalette.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .disabled(isPublishing || isCompressingVideo)

                        Button {
                            Task { await publishReel(action: visibility == "draft" ? "draft" : "publish") }
                        } label: {
                            Text(isPublishing ? "Uploading…" : "🚀 Publish Reel")
                                .font(.system(size: 13, weight: .heavy))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(LipslayPalette.coral)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .disabled(isPublishing || isCompressingVideo)
                    }
                }
                .padding(16)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("🎬 Reel & Camera Studio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") {
                        previewAudioPlayer?.pause()
                        dismiss()
                    }
                }
            }
            .task {
                await loadMusicLibrary()
            }
            .fullScreenCover(isPresented: $showHardwareCamera) {
                LipslayCameraStudioView(initialMode: .video, allowVideo: true) { media in
                    Task {
                        if media.kind == .video {
                            isCompressingVideo = true
                            let compressed = await ReelH264VideoCompressor.compressTo720pMP4(data: media.data, inputExtension: "mov")
                            isCompressingVideo = false
                            capturedData = compressed
                            capturedMimeType = "video/mp4"
                            capturedFilename = "studio_\(Int(Date().timeIntervalSince1970)).mp4"
                        } else {
                            capturedData = media.data
                            capturedMimeType = media.mimeType
                            capturedFilename = "studio_\(Int(Date().timeIntervalSince1970)).jpg"
                        }
                    }
                }
            }
            .sheet(isPresented: $showMusicPicker, onDismiss: {
                previewAudioPlayer?.pause()
                previewingTrackId = nil
            }) {
                musicPickerSheet
            }
        }
    }

    private var musicPickerSheet: some View {
        NavigationStack {
            Group {
                if musicTracks.isEmpty {
                    VStack(spacing: 12) {
                        Spacer()
                        Image(systemName: "music.note.list")
                            .font(.system(size: 40))
                            .foregroundColor(LipslayPalette.mute)
                        Text("No soundtracks available right now")
                            .font(.titleSmall)
                            .foregroundColor(LipslayPalette.ink)
                        Text("Studio audio tracks will appear here when published.")
                            .font(.caption)
                            .foregroundColor(LipslayPalette.mute)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(LipslayPalette.pageBg)
                } else {
                    List {
                        ForEach(musicTracks) { track in
                            HStack {
                                Button {
                                    selectedMusic = track
                                    previewAudioPlayer?.pause()
                                    showMusicPicker = false
                                } label: {
                                    HStack {
                                        Image(systemName: "music.note.list")
                                            .foregroundColor(LipslayPalette.coral)
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(track.title)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundColor(LipslayPalette.ink)
                                                if track.isCopyrightFreeVerified {
                                                    Text("✓ \(track.licenseType)")
                                                        .font(.system(size: 9.5, weight: .bold))
                                                        .foregroundColor(LipslayPalette.emerald)
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 2)
                                                        .background(LipslayPalette.emerald.opacity(0.14))
                                                        .clipShape(Capsule())
                                                }
                                            }
                                            Text("\(track.artist) • \(track.durationLabel)")
                                                .font(.caption2)
                                                .foregroundColor(LipslayPalette.mute)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)

                                Spacer()

                                if !track.audioUrl.isEmpty, let url = URL(string: track.audioUrl) {
                                    Button {
                                        if previewingTrackId == track.id {
                                            previewAudioPlayer?.pause()
                                            previewingTrackId = nil
                                        } else {
                                            previewAudioPlayer?.pause()
                                            let p = AVPlayer(url: url)
                                            previewAudioPlayer = p
                                            previewingTrackId = track.id
                                            p.play()
                                        }
                                    } label: {
                                        Image(systemName: previewingTrackId == track.id ? "stop.circle.fill" : "play.circle.fill")
                                            .font(.title3)
                                            .foregroundColor(LipslayPalette.navBlue)
                                    }
                                    .buttonStyle(.plain)
                                }

                                if selectedMusic?.id == track.id {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(LipslayPalette.emerald)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Studio Music Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { showMusicPicker = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func loadMusicLibrary() async {
        for endpoint in ["/v1/reels/sounds", "/reels/sounds", "/reels/music", "/reels/music-library"] {
            if let root = try? await api.get(endpoint, ttlSeconds: 60) {
                let d = root.json("data").object != nil ? root.json("data") : root
                let arr = !root.jsonArray("sounds").isEmpty
                    ? root.jsonArray("sounds")
                    : (!d.jsonArray("sounds").isEmpty
                        ? d.jsonArray("sounds")
                        : (!root.jsonArray("tracks").isEmpty ? root.jsonArray("tracks") : root.jsonArray("data")))
                if !arr.isEmpty {
                    musicTracks = arr.enumerated().map { ReelMusicTrack.from($0.element, index: $0.offset) }
                    return
                }
            }
        }
        musicTracks = []
    }

    private func publishReel(action: String) async {
        if CustomerReelMediaHelper.containsProhibitedAdultText("\(caption) \(serviceTag)") {
            publishError = "Caption or tag contains prohibited adult/explicit terms. Please revise to continue."
            return
        }

        guard let data = capturedData, !data.isEmpty else {
            publishError = "Please record or choose a video or photo from Gallery before publishing."
            return
        }

        isPublishing = true
        publishError = nil
        defer { isPublishing = false }

        let resolvedCaption = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedVisibility = action == "draft" ? "draft" : visibility

        var extras: [String: String] = [
            "caption": resolvedCaption,
            "description": resolvedCaption,
            "service_tag": serviceTag,
            "lens": selectedLens,
            "clip_duration": selectedDuration,
            "visibility": resolvedVisibility,
            "action": action,
            "media_type": capturedMimeType.hasPrefix("video/") ? "video" : "image"
        ]
        if !crossPostPlatforms.isEmpty {
            extras["cross_post_destinations"] = Array(crossPostPlatforms).sorted().joined(separator: ",")
        }
        if let music = selectedMusic {
            extras["music_id"] = music.id
            extras["music_title"] = music.title
            if !music.audioUrl.isEmpty {
                extras["audio_url"] = music.audioUrl
            }
        }

        let primaryField = capturedMimeType.hasPrefix("video/") ? "video" : "file"
        do {
            _ = try await api.postMultipart(
                "/reels",
                fileData: data,
                filename: capturedFilename,
                fieldName: primaryField,
                mimeType: capturedMimeType,
                extras: extras
            )
            onPublished()
            dismiss()
        } catch {
            if primaryField != "file",
               (try? await api.postMultipart(
                    "/reels",
                    fileData: data,
                    filename: capturedFilename,
                    fieldName: "file",
                    mimeType: capturedMimeType,
                    extras: extras
               )) != nil {
                onPublished()
                dismiss()
                return
            }
            publishError = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }
}

// MARK: - Universal Reels Search Sheet (`CustomerReelsSearchSheet`)

private struct CustomerReelSearchCreator: Identifiable {
    let id: Int
    let name: String
    let avatar: String
    let role: String
    let isExpert: Bool
    let followersCount: Int
    let sampleReel: BeautyReelItem?

    func toSeedReel() -> BeautyReelItem {
        if let sampleReel { return sampleReel }
        return BeautyReelItem(
            id: max(1, id),
            authorId: id,
            authorName: name,
            authorAvatar: avatar,
            authorRole: role,
            isExpertCreator: isExpert,
            caption: "",
            serviceId: 0,
            serviceTag: "",
            servicePrice: 0,
            musicTitle: "Original Audio",
            audioUrl: "",
            likesCount: 0,
            commentsCount: 0,
            viewsCount: 0,
            isLiked: false,
            isSaved: false,
            isFollowing: false,
            isPinned: false,
            visibility: "public",
            isDraft: false,
            thumbnailPath: avatar,
            videoUrl: "",
            isVideo: false
        )
    }
}

private struct CustomerReelSearchTag: Identifiable {
    let id: String
    let label: String
    let subtitle: String
    let isSound: Bool
    let queryTerm: String
}

struct CustomerReelsSearchSheet: View {
    let isHDQuality: Bool
    let onSelectReel: (BeautyReelItem) -> Void
    let onSelectCreator: (BeautyReelItem) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query: String = ""
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var errorMessage: String?
    @State private var matchedReels: [BeautyReelItem] = []
    @State private var matchedCreators: [CustomerReelSearchCreator] = []
    @State private var matchedTags: [CustomerReelSearchTag] = []

    private let api = AppEnvironment.shared.api

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundColor(LipslayPalette.mute)
                        TextField("Search reels, creators, sounds or #tags…", text: $query)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onSubmit {
                                Task { await runSearch() }
                            }
                        if !query.isEmpty {
                            Button {
                                query = ""
                                clearResults()
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(LipslayPalette.mute)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 42)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    if !trimmedQuery.isEmpty {
                        Button("Search") {
                            Task { await runSearch() }
                        }
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(LipslayPalette.coral)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                Divider()

                if trimmedQuery.isEmpty {
                    VStack(spacing: 12) {
                        Spacer()
                        Image(systemName: "sparkles.rectangle.stack")
                            .font(.system(size: 44))
                            .foregroundColor(LipslayPalette.coral.opacity(0.8))
                        Text("Search Lipslay Reels")
                            .font(.titleMedium)
                            .foregroundColor(LipslayPalette.ink)
                        Text("Type a beauty service, creator name, sound title, or #hashtag to discover matching reels.")
                            .font(.bodySmall)
                            .foregroundColor(LipslayPalette.mute)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 36)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if isSearching && matchedReels.isEmpty && matchedCreators.isEmpty && matchedTags.isEmpty {
                    VStack(spacing: 10) {
                        Spacer()
                        ProgressView()
                        Text("Searching Reels…")
                            .font(.caption)
                            .foregroundColor(LipslayPalette.mute)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let err = errorMessage, matchedReels.isEmpty && matchedCreators.isEmpty && matchedTags.isEmpty {
                    VStack(spacing: 10) {
                        Spacer()
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 34))
                            .foregroundColor(LipslayPalette.mute)
                        Text(err)
                            .font(.bodySmall)
                            .foregroundColor(LipslayPalette.mute)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if hasSearched && matchedReels.isEmpty && matchedCreators.isEmpty && matchedTags.isEmpty {
                    VStack(spacing: 10) {
                        Spacer()
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 36))
                            .foregroundColor(LipslayPalette.mute)
                        Text("No matches for \"\(trimmedQuery)\"")
                            .font(.titleSmall)
                            .foregroundColor(LipslayPalette.ink)
                        Text("Try another keyword, creator name, sound, or hashtag.")
                            .font(.caption)
                            .foregroundColor(LipslayPalette.mute)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            if !matchedCreators.isEmpty {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("Creators")
                                        .font(.titleSmall)
                                        .foregroundColor(LipslayPalette.ink)
                                        .padding(.horizontal, 16)

                                    ForEach(matchedCreators) { creator in
                                        Button {
                                            if let reel = creator.sampleReel {
                                                onSelectReel(reel)
                                            } else {
                                                onSelectCreator(creator.toSeedReel())
                                            }
                                        } label: {
                                            HStack(spacing: 12) {
                                                LipslayAsyncImage(path: creator.avatar)
                                                    .frame(width: 44, height: 44)
                                                    .clipShape(Circle())
                                                VStack(alignment: .leading, spacing: 2) {
                                                    HStack(spacing: 5) {
                                                        Text(creator.name)
                                                            .font(.subheadline.weight(.bold))
                                                            .foregroundColor(LipslayPalette.ink)
                                                        if creator.isExpert {
                                                            Text("★ Expert")
                                                                .font(.system(size: 10, weight: .bold))
                                                                .foregroundColor(.white)
                                                                .padding(.horizontal, 6)
                                                                .padding(.vertical, 2)
                                                                .background(LipslayPalette.coral)
                                                                .clipShape(Capsule())
                                                        }
                                                    }
                                                    Text(creator.followersCount > 0 ? "\(creator.role) • \(creator.followersCount) followers" : creator.role)
                                                        .font(.caption)
                                                        .foregroundColor(LipslayPalette.mute)
                                                }
                                                Spacer()
                                                Image(systemName: "chevron.right")
                                                    .font(.caption)
                                                    .foregroundColor(LipslayPalette.mute)
                                            }
                                            .padding(12)
                                            .background(LipslayPalette.surface2)
                                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                            .padding(.horizontal, 16)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            if !matchedTags.isEmpty {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("Sounds & Hashtags")
                                        .font(.titleSmall)
                                        .foregroundColor(LipslayPalette.ink)
                                        .padding(.horizontal, 16)

                                    ForEach(matchedTags) { tag in
                                        Button {
                                            query = tag.queryTerm
                                        } label: {
                                            HStack(spacing: 12) {
                                                Image(systemName: tag.isSound ? "music.note" : "number")
                                                    .font(.subheadline.weight(.bold))
                                                    .foregroundColor(LipslayPalette.coral)
                                                    .frame(width: 36, height: 36)
                                                    .background(LipslayPalette.coral.opacity(0.12))
                                                    .clipShape(Circle())
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(tag.label)
                                                        .font(.subheadline.weight(.semibold))
                                                        .foregroundColor(LipslayPalette.ink)
                                                    if !tag.subtitle.isEmpty {
                                                        Text(tag.subtitle)
                                                            .font(.caption)
                                                            .foregroundColor(LipslayPalette.mute)
                                                    }
                                                }
                                                Spacer()
                                                Image(systemName: "arrow.up.left")
                                                    .font(.caption)
                                                    .foregroundColor(LipslayPalette.mute)
                                            }
                                            .padding(12)
                                            .background(LipslayPalette.surface2)
                                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                            .padding(.horizontal, 16)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            if !matchedReels.isEmpty {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("Reels (\(matchedReels.count))")
                                        .font(.titleSmall)
                                        .foregroundColor(LipslayPalette.ink)
                                        .padding(.horizontal, 16)

                                    LazyVGrid(
                                        columns: [
                                            GridItem(.flexible(), spacing: 10),
                                            GridItem(.flexible(), spacing: 10)
                                        ],
                                        spacing: 10
                                    ) {
                                        ForEach(matchedReels) { reel in
                                            Button {
                                                onSelectReel(reel)
                                            } label: {
                                                ZStack(alignment: .bottomLeading) {
                                                    LipslayAsyncImage(path: reel.thumbnailPath)
                                                        .frame(height: 210)
                                                        .frame(maxWidth: .infinity)
                                                        .clipped()

                                                    LinearGradient(
                                                        colors: [.clear, .black.opacity(0.75)],
                                                        startPoint: .center,
                                                        endPoint: .bottom
                                                    )

                                                    VStack(alignment: .leading, spacing: 3) {
                                                        Text(reel.authorName)
                                                            .font(.caption.weight(.bold))
                                                            .foregroundColor(.white)
                                                            .lineLimit(1)
                                                        if !reel.caption.isEmpty {
                                                            Text(reel.caption)
                                                                .font(.caption2)
                                                                .foregroundColor(.white.opacity(0.88))
                                                                .lineLimit(2)
                                                        }
                                                        HStack(spacing: 6) {
                                                            Label("\(reel.viewsCount)", systemImage: "play.fill")
                                                            Label("\(reel.likesCount)", systemImage: "heart.fill")
                                                        }
                                                        .font(.system(size: 10, weight: .semibold))
                                                        .foregroundColor(.white.opacity(0.85))
                                                    }
                                                    .padding(10)
                                                }
                                                .frame(height: 210)
                                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                }
                            }
                        }
                        .padding(.vertical, 14)
                    }
                }
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Search Reels")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task(id: query) {
                let q = trimmedQuery
                if q.isEmpty {
                    clearResults()
                    return
                }
                try? await Task.sleep(nanoseconds: 280_000_000)
                guard !Task.isCancelled else { return }
                await runSearch()
            }
        }
        .presentationDetents([.large])
    }

    @MainActor
    private func clearResults() {
        isSearching = false
        hasSearched = false
        errorMessage = nil
        matchedReels = []
        matchedCreators = []
        matchedTags = []
    }

    @MainActor
    private func runSearch() async {
        let q = trimmedQuery
        guard !q.isEmpty else {
            clearResults()
            return
        }
        isSearching = true
        errorMessage = nil
        defer {
            isSearching = false
            hasSearched = true
        }

        let encoded = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? q
        var resolvedRoot: LipslayJSON?
        for endpoint in ["/reels/search?q=\(encoded)", "/v1/reels/search?q=\(encoded)"] {
            if let root = try? await api.get(endpoint, ttlSeconds: 0) {
                resolvedRoot = root
                break
            }
        }

        guard let root = resolvedRoot else {
            matchedReels = []
            matchedCreators = []
            matchedTags = []
            errorMessage = "Unable to search Reels right now. Please try again."
            return
        }

        let dataObj = root.json("data").object != nil ? root.json("data") : root
        var parsedReels = ReelsViewModel.parseReels(from: root, hd: isHDQuality)
        if parsedReels.isEmpty {
            let resultsArr = !dataObj.jsonArray("results").isEmpty ? dataObj.jsonArray("results") : root.jsonArray("results")
            if !resultsArr.isEmpty {
                parsedReels = ReelsViewModel.parseReels(from: LipslayJSON(["reels": resultsArr.map { $0.raw ?? [:] }]), hd: isHDQuality)
            }
        }
        matchedReels = parsedReels

        let creatorRows = !dataObj.jsonArray("creators").isEmpty
            ? dataObj.jsonArray("creators")
            : (!root.jsonArray("creators").isEmpty
                ? root.jsonArray("creators")
                : (!dataObj.jsonArray("users").isEmpty ? dataObj.jsonArray("users") : root.jsonArray("users")))

        var creators: [CustomerReelSearchCreator] = []
        var seenCreatorIds = Set<Int>()
        for c in creatorRows {
            let cid = c.int("id", default: c.int("user_id", default: 0))
            let cname = c.string("name", default: c.string("author_name"))
            guard !cname.isEmpty else { continue }
            if cid > 0 && seenCreatorIds.contains(cid) { continue }
            if cid > 0 { seenCreatorIds.insert(cid) }
            let role = c.string("role", default: c.string("specialty", default: "Creator"))
            let isExpert = c.bool("is_expert", default: c.bool("is_staff", default: role.lowercased().contains("expert") || role.lowercased().contains("specialist")))
            let sample = parsedReels.first(where: { cid > 0 && $0.authorId == cid })
            creators.append(
                CustomerReelSearchCreator(
                    id: cid > 0 ? cid : (creators.count + 1),
                    name: cname,
                    avatar: MediaURL.resolve(c.string("avatar", default: c.string("profile_image"))),
                    role: role,
                    isExpert: isExpert,
                    followersCount: c.int("followers_count", default: 0),
                    sampleReel: sample
                )
            )
        }
        matchedCreators = creators

        var tags: [CustomerReelSearchTag] = []
        let soundRows = !dataObj.jsonArray("sounds").isEmpty
            ? dataObj.jsonArray("sounds")
            : (!root.jsonArray("sounds").isEmpty
                ? root.jsonArray("sounds")
                : (!dataObj.jsonArray("tracks").isEmpty ? dataObj.jsonArray("tracks") : root.jsonArray("music")))
        for (idx, s) in soundRows.enumerated() {
            let title = s.string("title", default: s.string("name", default: s.string ?? ""))
            guard !title.isEmpty else { continue }
            let artist = s.string("artist", default: "Lipslay Studio Audio")
            tags.append(
                CustomerReelSearchTag(
                    id: "sound-\(idx)-\(title)",
                    label: title,
                    subtitle: artist,
                    isSound: true,
                    queryTerm: title
                )
            )
        }

        let hashtagRows = !dataObj.jsonArray("hashtags").isEmpty
            ? dataObj.jsonArray("hashtags")
            : (!root.jsonArray("hashtags").isEmpty
                ? root.jsonArray("hashtags")
                : (!dataObj.jsonArray("tags").isEmpty ? dataObj.jsonArray("tags") : root.jsonArray("tags")))
        for (idx, h) in hashtagRows.enumerated() {
            let rawTag = h.string("tag", default: h.string("name", default: h.string ?? ""))
            guard !rawTag.isEmpty else { continue }
            let clean = rawTag.hasPrefix("#") ? rawTag : "#\(rawTag)"
            let count = h.int("reels_count", default: h.int("count", default: 0))
            tags.append(
                CustomerReelSearchTag(
                    id: "tag-\(idx)-\(clean)",
                    label: clean,
                    subtitle: count > 0 ? "\(count) reels" : "Hashtag",
                    isSound: false,
                    queryTerm: clean.replacingOccurrences(of: "#", with: "")
                )
            )
        }
        matchedTags = tags
    }
}

// MARK: - Creator Reels Analytics Sheet (v1.4.97/v1.4.98 LOCK-207 Parity)

struct CustomerReelsAnalyticsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var windowDays: Int = 7
    @State private var isLoading: Bool = true
    @State private var totalViews: Int = 0
    @State private var totalLikes: Int = 0
    @State private var totalComments: Int = 0
    @State private var totalShares: Int = 0
    @State private var topReels: [LipslayJSON] = []
    @State private var statusMessage: String? = nil

    private let api = AppEnvironment.shared.api

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("Timeframe", selection: $windowDays) {
                        Text("Last 7 Days").tag(7)
                        Text("Last 30 Days").tag(30)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .onChange(of: windowDays) { _, _ in
                        Task { await loadAnalytics() }
                    }

                    if !SessionStore.shared.isLoggedIn {
                        LipslayEmptyState(
                            icon: "chart.bar.xaxis",
                            title: "Sign in for Creator Analytics",
                            subtitle: "View your Reel plays, likes, comments, shares, and top-performing videos."
                        )
                        .padding(.top, 36)
                    } else if isLoading {
                        ProgressView("Loading analytics…")
                            .padding(.top, 48)
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            kpiCard("Total Views", value: "\(totalViews)", icon: "play.fill", color: LipslayPalette.navBlue)
                            kpiCard("Total Likes", value: "\(totalLikes)", icon: "heart.fill", color: LipslayPalette.coral)
                            kpiCard("Comments", value: "\(totalComments)", icon: "bubble.right.fill", color: LipslayPalette.emerald)
                            kpiCard("Shares", value: "\(totalShares)", icon: "arrowshape.turn.up.right.fill", color: LipslayPalette.atelierGoldAccent)
                        }
                        .padding(.horizontal, 16)

                        if let statusMessage {
                            Text(statusMessage)
                                .font(.caption)
                                .foregroundColor(LipslayPalette.mute)
                                .padding(.horizontal, 16)
                        }

                        if !topReels.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Top Performing Reels")
                                    .font(.titleSmall)
                                    .foregroundColor(LipslayPalette.ink)
                                ForEach(Array(topReels.enumerated()), id: \.offset) { idx, row in
                                    HStack(spacing: 12) {
                                        Text("#\(idx + 1)")
                                            .font(.caption.weight(.heavy))
                                            .foregroundColor(LipslayPalette.coral)
                                            .frame(width: 24)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(row.string("caption", default: row.string("title", default: "Lipslay Reel")))
                                                .font(.bodySmall.weight(.semibold))
                                                .foregroundColor(LipslayPalette.ink)
                                                .lineLimit(1)
                                            Text("\(row.int("views_count", default: row.int("views"))) views • \(row.int("likes_count", default: row.int("likes"))) likes")
                                                .font(.caption2)
                                                .foregroundColor(LipslayPalette.mute)
                                        }
                                        Spacer()
                                    }
                                    .padding(12)
                                    .background(LipslayPalette.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                }
                .padding(.bottom, 28)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Creator Analytics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                await loadAnalytics()
            }
        }
    }

    private func kpiCard(_ title: String, value: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(color)
            Text(value)
                .font(.system(size: 24, weight: .heavy))
                .foregroundColor(LipslayPalette.ink)
            Text(title)
                .font(.caption)
                .foregroundColor(LipslayPalette.mute)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func loadAnalytics() async {
        guard SessionStore.shared.isLoggedIn else {
            isLoading = false
            return
        }
        isLoading = true
        defer { isLoading = false }
        statusMessage = nil
        let paths = [
            "/v1/reels/creator/analytics?days=\(windowDays)",
            "/reels/creator/analytics?days=\(windowDays)",
            "/discover/reels/creator/analytics?days=\(windowDays)"
        ]
        for path in paths {
            if let res = try? await api.get(path) {
                let d = res.json("data").object != nil ? res.json("data") : res
                let s = d.json("summary").object != nil ? d.json("summary") : d
                totalViews = s.int("total_views", default: s.int("views"))
                totalLikes = s.int("total_likes", default: s.int("likes"))
                totalComments = s.int("total_comments", default: s.int("comments"))
                totalShares = s.int("total_shares", default: s.int("shares"))
                topReels = !d.jsonArray("top_reels").isEmpty ? d.jsonArray("top_reels") : d.jsonArray("reels")
                return
            }
        }
        statusMessage = "Publish a Reel to start tracking live engagement insights."
    }
}
