import SwiftUI
import AVKit

/// Resolves the canonical backend `media_key` (`photo:<id>` | `video:<id>` | `video:yt-<code`>)
/// expected by `/portfolio/like`, `/portfolio/comments`, and `/portfolio/save`.
enum PortfolioMediaKey {
    static func resolve(for item: LipslayJSON) -> String {
        let explicitKey = item.string("media_key").trimmingCharacters(in: .whitespacesAndNewlines)
        if explicitKey.hasPrefix("photo:") || explicitKey.hasPrefix("video:") {
            return explicitKey
        }
        let rawId = item.string("id").trimmingCharacters(in: .whitespacesAndNewlines)
        if rawId.hasPrefix("photo:") || rawId.hasPrefix("video:") {
            return rawId
        }
        let mediaType = item.string("media_type", default: item.string("type")).lowercased()
        let ytId = item.string("youtube_id").trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = (mediaType == "video" || !ytId.isEmpty) ? "video" : "photo"
        let intId = item.int("media_id", default: item.int("id"))
        if intId > 0 {
            return "\(prefix):\(intId)"
        }
        if !rawId.isEmpty {
            return "\(prefix):\(rawId)"
        }
        if !ytId.isEmpty {
            return "video:yt-\(ytId)"
        }
        return ""
    }

    static func imageURL(for item: LipslayJSON) -> String {
        let candidates = [
            item.string("url"),
            item.string("image"),
            item.string("thumb"),
            item.string("media_url")
        ]
        return candidates.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? ""
    }

    static func thumbURL(for item: LipslayJSON) -> String {
        let candidates = [
            item.string("thumb"),
            item.string("image"),
            item.string("url")
        ]
        return candidates.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? ""
    }

    static func caption(for item: LipslayJSON) -> String {
        let cap = item.string("caption").trimmingCharacters(in: .whitespacesAndNewlines)
        if !cap.isEmpty { return cap }
        let title = item.string("title").trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { return title }
        return item.string("album").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct PortfolioViewerPresentation: Identifiable {
    let id = UUID()
    let initialIndex: Int
}

struct PortfolioMediaEngagement {
    var liked: Bool
    var likeCount: Int
    var commentCount: Int
    var saved: Bool
}

/// Full-screen Expert Portfolio Viewer (`ExpertPortfolioAndBookingComponents.kt` parity):
///  - Swipeable gallery (`TabView` `.page`) with video playback support
///  - Optimistic Like toggle with revert + real error reporting (`/portfolio/like`)
///  - Comments bottom sheet with live list + post (`/portfolio/comments`)
///  - Optimistic Save bookmark toggle with revert (`/portfolio/save`)
///  - Share link & Book This Look CTA
struct PortfolioMediaViewerSheet: View {
    let items: [LipslayJSON]
    let initialIndex: Int
    let staffUserId: Int
    let city: String
    let slug: String
    var onEngagementChanged: ((String, PortfolioMediaEngagement) -> Void)? = nil
    var onBookLook: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var session = SessionStore.shared

    @State private var currentIndex: Int
    @State private var liked = false
    @State private var likeCount = 0
    @State private var commentCount = 0
    @State private var saved = false
    @State private var likeBusy = false
    @State private var saveBusy = false
    @State private var actionError: String?
    @State private var showCommentsSheet = false
    @State private var showLoginSheet = false
    @State private var videoPlayer: AVPlayer?
    @State private var activeVideoKey: String = ""

    private let api = AppEnvironment.shared.api

    init(
        items: [LipslayJSON],
        initialIndex: Int,
        staffUserId: Int,
        city: String,
        slug: String,
        onEngagementChanged: ((String, PortfolioMediaEngagement) -> Void)? = nil,
        onBookLook: (() -> Void)? = nil
    ) {
        self.items = items
        let safeIdx = items.indices.contains(initialIndex) ? initialIndex : 0
        self.initialIndex = safeIdx
        self.staffUserId = staffUserId
        self.city = city
        self.slug = slug
        self.onEngagementChanged = onEngagementChanged
        self.onBookLook = onBookLook
        _currentIndex = State(initialValue: safeIdx)
    }

    private var currentItem: LipslayJSON? {
        items.indices.contains(currentIndex) ? items[currentIndex] : nil
    }

    private var currentMediaKey: String {
        guard let item = currentItem else { return "" }
        return PortfolioMediaKey.resolve(for: item)
    }

    private var shareURL: URL? {
        guard !slug.isEmpty else { return nil }
        let safeCity = (city.isEmpty || city == "all") ? "dubai" : city
        let encodedCity = safeCity.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? safeCity
        let encodedSlug = slug.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? slug
        var str = "\(AppConfig.origin)/beauty/\(encodedCity)/p/\(encodedSlug)?tab=portfolio"
        if !currentMediaKey.isEmpty,
           let encodedKey = currentMediaKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            str += "&m=\(encodedKey)"
        }
        return URL(string: str)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if items.isEmpty {
                VStack(spacing: 12) {
                    Text("No portfolio items")
                        .font(.titleMedium)
                        .foregroundColor(.white)
                    Button("Close") { dismiss() }
                        .foregroundColor(LipslayPalette.luxeGoldChampagne)
                }
            } else {
                TabView(selection: $currentIndex) {
                    ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                        mediaStage(for: item, index: idx)
                            .tag(idx)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .ignoresSafeArea(edges: .horizontal)

                VStack(spacing: 0) {
                    topBar
                    Spacer()
                    bottomBar
                }
            }
        }
        .task(id: currentIndex) {
            seedCurrentItemState()
            configureVideoIfNeeded()
            await refreshEngagement()
        }
        .onDisappear {
            videoPlayer?.pause()
            videoPlayer = nil
        }
        .onChange(of: session.isLoggedIn) { _, isLoggedIn in
            if isLoggedIn {
                showLoginSheet = false
                Task { await refreshEngagement() }
            }
        }
        .sheet(isPresented: $showCommentsSheet) {
            if let item = currentItem {
                PortfolioCommentsSheet(
                    mediaKey: currentMediaKey,
                    staffUserId: staffUserId,
                    caption: PortfolioMediaKey.caption(for: item),
                    onCommentCountChanged: { newCount in
                        commentCount = newCount
                        notifyEngagement()
                    }
                )
            }
        }
        .sheet(isPresented: $showLoginSheet) {
            LoginView(vm: AppEnvironment.shared.auth) {
                showLoginSheet = false
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: liked)
        .sensoryFeedback(.impact(weight: .light), trigger: saved)
    }

    // MARK: - Media Stage

    @ViewBuilder
    private func mediaStage(for item: LipslayJSON, index: Int) -> some View {
        let mediaUrl = PortfolioMediaKey.imageURL(for: item)
        let thumbUrl = PortfolioMediaKey.thumbURL(for: item)
        let ytId = item.string("youtube_id").trimmingCharacters(in: .whitespacesAndNewlines)
        let mediaType = item.string("type", default: item.string("media_type")).lowercased()
        let isLocalVideo = mediaType == "video" && ytId.isEmpty && !mediaUrl.isEmpty

        ZStack {
            if mediaType == "video" && !ytId.isEmpty {
                VStack(spacing: 14) {
                    LipslayAsyncImage(path: thumbUrl.isEmpty ? mediaUrl : thumbUrl, contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: 360)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    if let ytURL = URL(string: "https://www.youtube.com/watch?v=\(ytId)") {
                        Link(destination: ytURL) {
                            Label("Watch Video on YouTube", systemImage: "play.rectangle.fill")
                                .font(.labelLarge)
                                .foregroundColor(.white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(LipslayPalette.coral)
                                .clipShape(Capsule())
                        }
                    }
                }
                .padding(.horizontal, 16)
            } else if isLocalVideo, index == currentIndex, let player = videoPlayer {
                VideoPlayer(player: player)
                    .padding(.vertical, 64)
            } else {
                LipslayAsyncImage(path: mediaUrl, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, 52)
                    .padding(.bottom, 160)
            }
        }
    }

    // MARK: - Top & Bottom Chrome

    private var topBar: some View {
        HStack {
            Text("\(currentIndex + 1) / \(items.count)")
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.45))
                .clipShape(Capsule())

            Spacer()

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 36, height: 36)
                    .background(Color.black.opacity(0.5))
                    .clipShape(Circle())
            }
            .accessibilityLabel("Close portfolio viewer")
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private var bottomBar: some View {
        let cap = currentItem.map { PortfolioMediaKey.caption(for: $0) } ?? ""
        return VStack(alignment: .leading, spacing: 10) {
            if let actionError, !actionError.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundColor(Color(hex: 0xFCA5A5))
                    Text(actionError)
                        .font(.caption.weight(.medium))
                        .foregroundColor(.white)
                        .lineLimit(2)
                    Spacer()
                    Button {
                        self.actionError = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.7))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(LipslayPalette.danger.opacity(0.88))
                .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
            }

            if !cap.isEmpty {
                Text(cap)
                    .font(.bodySmall.weight(.medium))
                    .foregroundColor(.white.opacity(0.95))
                    .lineLimit(2)
            }

            if likeCount > 0 || commentCount > 0 {
                Text(engagementSummaryText)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white.opacity(0.78))
            }

            HStack(spacing: 16) {
                Button {
                    Task { await toggleLike() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: liked ? "heart.fill" : "heart")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(liked ? LipslayPalette.rose : .white)
                        Text(likeCount > 0 ? "\(likeCount)" : "Like")
                            .font(.labelMedium)
                            .foregroundColor(.white)
                    }
                    .padding(.vertical, 6)
                }
                .disabled(likeBusy)
                .buttonStyle(.plain)

                Button {
                    actionError = nil
                    showCommentsSheet = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bubble.right")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundColor(.white)
                        Text(commentCount > 0 ? "\(commentCount)" : "Comments")
                            .font(.labelMedium)
                            .foregroundColor(.white)
                    }
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)

                if let shareURL {
                    ShareLink(item: shareURL) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.vertical, 6)
                    }
                }

                Spacer()

                Button {
                    Task { await toggleSave() }
                } label: {
                    Image(systemName: saved ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(saved ? LipslayPalette.luxeGoldChampagne : .white)
                        .padding(8)
                        .background(Color.white.opacity(0.14))
                        .clipShape(Circle())
                }
                .disabled(saveBusy)
                .buttonStyle(.plain)
            }

            if let onBookLook {
                LipslayPrimaryButton(title: "Book This Look", icon: "calendar.badge.plus") {
                    dismiss()
                    onBookLook()
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 24)
        .padding(.bottom, 16)
        .background(
            LinearGradient(
                colors: [.clear, Color.black.opacity(0.72), Color.black.opacity(0.92)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        )
    }

    private var engagementSummaryText: String {
        var parts: [String] = []
        if likeCount > 0 {
            parts.append("\(likeCount) \(likeCount == 1 ? "like" : "likes")")
        }
        if commentCount > 0 {
            parts.append("\(commentCount) \(commentCount == 1 ? "comment" : "comments")")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - State & Networking

    private func seedCurrentItemState() {
        actionError = nil
        guard let item = currentItem else { return }
        liked = item.bool("liked")
        likeCount = item.int("like_count")
        commentCount = item.int("comment_count")
        saved = item.bool("saved")
    }

    private func configureVideoIfNeeded() {
        guard let item = currentItem else {
            videoPlayer?.pause()
            videoPlayer = nil
            activeVideoKey = ""
            return
        }
        let mediaType = item.string("type", default: item.string("media_type")).lowercased()
        let ytId = item.string("youtube_id").trimmingCharacters(in: .whitespacesAndNewlines)
        let mediaUrl = PortfolioMediaKey.imageURL(for: item)
        let key = "\(currentIndex):\(mediaUrl)"
        guard mediaType == "video", ytId.isEmpty, let url = MediaURL.resolveURL(mediaUrl) else {
            videoPlayer?.pause()
            videoPlayer = nil
            activeVideoKey = ""
            return
        }
        if activeVideoKey != key {
            videoPlayer?.pause()
            activeVideoKey = key
            let player = AVPlayer(url: url)
            videoPlayer = player
            player.play()
        }
    }

    private func notifyEngagement() {
        guard !currentMediaKey.isEmpty else { return }
        onEngagementChanged?(
            currentMediaKey,
            PortfolioMediaEngagement(liked: liked, likeCount: likeCount, commentCount: commentCount, saved: saved)
        )
    }

    private func refreshEngagement() async {
        let key = currentMediaKey
        guard !key.isEmpty,
              let encodedKey = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return
        }

        if let likeRes = try? await api.get("/portfolio/like?media_key=\(encodedKey)") {
            liked = likeRes.bool("liked", default: liked)
            likeCount = likeRes.int("like_count", default: likeCount)
        }
        if let commRes = try? await api.get("/portfolio/comments?media_key=\(encodedKey)") {
            commentCount = commRes.int("comment_count", default: commentCount)
        }
        if session.isLoggedIn,
           let saveRes = try? await api.get("/portfolio/save/check?media_key=\(encodedKey)") {
            saved = saveRes.bool("saved", default: saved)
        }
        notifyEngagement()
    }

    private func toggleLike() async {
        guard session.isLoggedIn else {
            showLoginSheet = true
            return
        }
        let key = currentMediaKey
        guard !key.isEmpty, staffUserId > 0 else {
            actionError = "Like is unavailable for this portfolio item."
            return
        }
        guard !likeBusy else { return }

        let previousLiked = liked
        let previousCount = likeCount
        liked = !previousLiked
        likeCount = max(0, previousCount + (liked ? 1 : -1))
        actionError = nil
        likeBusy = true
        defer { likeBusy = false }

        do {
            let res = try await api.post("/portfolio/like", [
                "media_key": key,
                "staff_user_id": staffUserId
            ])
            liked = res.bool("liked", default: liked)
            likeCount = res.int("like_count", default: likeCount)
            notifyEngagement()
        } catch {
            liked = previousLiked
            likeCount = previousCount
            actionError = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    private func toggleSave() async {
        guard session.isLoggedIn else {
            showLoginSheet = true
            return
        }
        guard let item = currentItem else { return }
        let key = currentMediaKey
        guard !key.isEmpty, staffUserId > 0 else {
            actionError = "Save is unavailable for this portfolio item."
            return
        }
        guard !saveBusy else { return }

        let previousSaved = saved
        saved = !previousSaved
        actionError = nil
        saveBusy = true
        defer { saveBusy = false }

        do {
            let res = try await api.post("/portfolio/save", [
                "media_key": key,
                "staff_user_id": staffUserId,
                "city": (city.isEmpty || city == "all") ? "dubai" : city,
                "slug": slug,
                "thumb": PortfolioMediaKey.thumbURL(for: item),
                "caption": PortfolioMediaKey.caption(for: item)
            ])
            saved = res.bool("saved", default: saved)
            notifyEngagement()
        } catch {
            saved = previousSaved
            actionError = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }
}

// MARK: - Portfolio Comments Sheet (`GET /portfolio/comments` + `POST /portfolio/comments`)

struct PortfolioCommentsSheet: View {
    let mediaKey: String
    let staffUserId: Int
    let caption: String
    var onCommentCountChanged: ((Int) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var session = SessionStore.shared

    @State private var comments: [LipslayJSON] = []
    @State private var commentDraft = ""
    @State private var isLoading = true
    @State private var isPosting = false
    @State private var errorMessage: String?
    @State private var infoNotice: String?
    @State private var showLoginSheet = false
    @State private var postTrigger = 0

    private let api = AppEnvironment.shared.api

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let errorMessage, !errorMessage.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(LipslayPalette.danger)
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundColor(LipslayPalette.danger)
                        Spacer()
                    }
                    .padding(12)
                    .background(LipslayPalette.danger.opacity(0.1))
                }

                if let infoNotice, !infoNotice.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundColor(LipslayPalette.amber)
                        Text(infoNotice)
                            .font(.caption)
                            .foregroundColor(LipslayPalette.ink)
                        Spacer()
                    }
                    .padding(12)
                    .background(LipslayPalette.amber.opacity(0.14))
                }

                Group {
                    if isLoading && comments.isEmpty {
                        Spacer()
                        ProgressView("Loading comments…")
                        Spacer()
                    } else if comments.isEmpty {
                        Spacer()
                        LipslayEmptyState(
                            icon: "text.bubble",
                            title: "No comments yet",
                            subtitle: caption.isEmpty ? "Be the first to share a comment on this look." : "Be the first to comment on \"\(caption)\"."
                        )
                        Spacer()
                    } else {
                        List {
                            ForEach(Array(comments.enumerated()), id: \.offset) { _, comment in
                                commentRow(comment, isReply: false)
                                    .listRowBackground(LipslayPalette.pageBg)
                                let replies = comment.jsonArray("replies")
                                ForEach(Array(replies.enumerated()), id: \.offset) { _, reply in
                                    commentRow(reply, isReply: true)
                                        .padding(.leading, 24)
                                        .listRowBackground(LipslayPalette.pageBg)
                                }
                            }
                        }
                        .listStyle(.plain)
                        .refreshable { await loadComments() }
                    }
                }

                Divider()
                    .background(LipslayPalette.border)

                HStack(spacing: 10) {
                    TextField("Add a comment…", text: $commentDraft, axis: .vertical)
                        .lineLimit(1...3)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(LipslayPalette.surface2)
                        .foregroundColor(LipslayPalette.ink)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                        .onChange(of: commentDraft) { _, newValue in
                            if newValue.count > 500 {
                                commentDraft = String(newValue.prefix(500))
                            }
                        }

                    Button {
                        Task { await postComment() }
                    } label: {
                        if isPosting {
                            ProgressView()
                                .tint(LipslayPalette.atelierOnGold)
                                .frame(width: 56, height: 38)
                        } else {
                            Text("Post")
                                .font(.labelLarge)
                                .foregroundColor(canSubmit ? LipslayPalette.atelierOnGold : LipslayPalette.mute)
                                .frame(width: 56, height: 38)
                        }
                    }
                    .background(canSubmit ? LipslayPalette.luxeGoldChampagne : LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    .disabled(!canSubmit || isPosting)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(LipslayPalette.surface)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Comments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                await loadComments()
            }
            .sheet(isPresented: $showLoginSheet) {
                LoginView(vm: AppEnvironment.shared.auth) {
                    showLoginSheet = false
                }
            }
            .onChange(of: session.isLoggedIn) { _, isLoggedIn in
                if isLoggedIn {
                    showLoginSheet = false
                }
            }
            .sensoryFeedback(.success, trigger: postTrigger)
        }
        .presentationDetents([.medium, .large])
    }

    private var canSubmit: Bool {
        commentDraft.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2
    }

    private func commentRow(_ item: LipslayJSON, isReply: Bool) -> some View {
        let author = item.string("author", default: "Guest")
        let bodyText = item.string("body")
        let createdAt = item.string("created_at")

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(author)
                    .font(isReply ? .caption.weight(.bold) : .titleSmall)
                    .foregroundColor(LipslayPalette.ink)
                if !createdAt.isEmpty {
                    Text(String(createdAt.prefix(10)))
                        .font(.caption2)
                        .foregroundColor(LipslayPalette.subtle)
                }
            }
            Text(bodyText)
                .font(.bodySmall)
                .foregroundColor(LipslayPalette.body)
        }
        .padding(.vertical, 4)
    }

    private func loadComments() async {
        guard !mediaKey.isEmpty,
              let encodedKey = mediaKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            isLoading = false
            errorMessage = "Comments are unavailable for this item."
            return
        }
        isLoading = true
        defer { isLoading = false }
        errorMessage = nil

        do {
            let res = try await api.get("/portfolio/comments?media_key=\(encodedKey)")
            comments = res.jsonArray("comments")
            let count = res.int("comment_count", default: comments.count)
            onCommentCountChanged?(count)
        } catch {
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    private func postComment() async {
        guard session.isLoggedIn else {
            showLoginSheet = true
            return
        }
        let bodyText = commentDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard bodyText.count >= 2 else { return }
        guard !mediaKey.isEmpty, staffUserId > 0 else {
            errorMessage = "Unable to post comment for this portfolio item."
            return
        }
        guard !isPosting else { return }

        isPosting = true
        errorMessage = nil
        infoNotice = nil
        defer { isPosting = false }

        do {
            let res = try await api.post("/portfolio/comments", [
                "media_key": mediaKey,
                "staff_user_id": staffUserId,
                "body": bodyText
            ])
            commentDraft = ""
            postTrigger += 1
            let newCount = res.int("comment_count", default: comments.count + 1)
            onCommentCountChanged?(newCount)
            if res.bool("hidden") {
                infoNotice = res.string("message", default: "Comment saved but hidden (contact details are not allowed).")
            } else {
                await loadComments()
            }
        } catch {
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }
}
