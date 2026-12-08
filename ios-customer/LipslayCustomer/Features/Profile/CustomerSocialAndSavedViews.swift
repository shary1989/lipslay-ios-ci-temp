import SwiftUI
import Foundation
import CoreLocation
import AVKit

struct SocialMediaPreviewItem: Identifiable {
    let id = UUID()
    let url: String
    let title: String
    let isVideo: Bool
}

struct SocialMediaPreviewSheet: View {
    let item: SocialMediaPreviewItem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if item.isVideo, let videoURL = URL(string: MediaURL.resolve(item.url)) {
            NavigationStack {
                ZStack {
                    Color.black.ignoresSafeArea()
                    VideoPlayer(player: AVPlayer(url: videoURL))
                        .ignoresSafeArea(edges: .bottom)
                }
                .navigationTitle(item.title.isEmpty ? "Reel Preview" : item.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Close") { dismiss() }
                            .foregroundColor(.white)
                    }
                }
            }
        } else {
            CustomerMediaLightboxSheet(
                mediaUrl: item.url,
                title: item.title.isEmpty ? "Photo Preview" : item.title
            )
        }
    }
}

// MARK: - 1. Public Creator / Customer Social Profile (`UserSocialProfileScreen.kt` Parity)
// LOCK-140: Never expose private email or phone numbers on public social profiles.

struct CreatorMediaPost: Identifiable {
    let id: Int
    let mediaUrl: String
    let thumbUrl: String
    let mediaType: String
    let caption: String
    let likeCount: Int
    let viewCount: Int
    let commentCount: Int
}

struct SocialFollowUserItem: Identifiable {
    let id: Int
    let name: String
    let handle: String
    let avatar: String
    let roleBadge: String
}

struct UserSocialProfileView: View {
    let userId: Int
    var initialName: String = ""

    @Environment(\.dismiss) private var dismiss
    @State private var name: String = ""
    @State private var handle: String = ""
    @State private var roleBadge: String = ""
    @State private var bio: String = ""
    @State private var photo: String = ""
    @State private var isExpert: Bool = false
    @State private var city: String = "dubai"
    @State private var slug: String = ""
    @State private var isFollowing: Bool = false
    @State private var followersCount: Int = 0
    @State private var followingCount: Int = 0
    @State private var totalLikes: Int = 0
    @State private var posts: [CreatorMediaPost] = []
    @State private var selectedTab: Int = 0 // 0 = Reels, 1 = Photos & Posts
    @State private var isLoading = false
    @State private var openedConversation: LipslayJSON?
    @State private var navigateToChat = false
    @State private var showFollowListKind: String?
    @State private var followUsers: [SocialFollowUserItem] = []
    @State private var previewItem: SocialMediaPreviewItem?
    @State private var showReportSheet = false
    @State private var isBlocking = false
    @State private var showBlockSuccessAlert = false
    @State private var blockErrorMessage: String?

    private let api = AppEnvironment.shared.api
    private let gridCols = [
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4)
    ]

    private var filteredPosts: [CreatorMediaPost] {
        if selectedTab == 0 {
            return posts.filter { $0.mediaType.lowercased() == "video" || $0.mediaUrl.lowercased().hasSuffix(".mp4") }
        }
        return posts.filter { $0.mediaType.lowercased() != "video" && !$0.mediaUrl.lowercased().hasSuffix(".mp4") }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                // Avatar + Handle + 4-Stat Bar
                VStack(spacing: 10) {
                    LipslayAsyncImage(path: photo)
                        .frame(width: 86, height: 86)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(LipslayPalette.luxeGold, lineWidth: 2))

                    HStack(spacing: 6) {
                        Text(name.isEmpty ? (initialName.isEmpty ? "Lipslay Creator" : initialName) : name)
                            .font(.headlineSmall)
                            .foregroundStyle(LipslayPalette.ink)
                        if isExpert || !roleBadge.isEmpty {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundStyle(LipslayPalette.navBlue)
                        }
                    }

                    if !handle.isEmpty {
                        Text(handle.hasPrefix("@") ? handle : "@\(handle)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LipslayPalette.mute)
                    }

                    if !roleBadge.isEmpty {
                        Text(roleBadge.uppercased())
                            .font(.caption2.weight(.heavy))
                            .foregroundStyle(LipslayPalette.coral)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(LipslayPalette.coral.opacity(0.12))
                            .clipShape(Capsule())
                    }

                    if !bio.isEmpty {
                        Text(bio)
                            .font(.bodySmall)
                            .foregroundStyle(LipslayPalette.body)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }

                    // 4-Stat Row
                    HStack(spacing: 24) {
                        statCell(value: "\(posts.count)", label: "Posts")
                        Button {
                            Task { await openFollowSheet(kind: "followers") }
                        } label: {
                            statCell(value: "\(followersCount)", label: "Followers")
                        }
                        .buttonStyle(.plain)

                        Button {
                            Task { await openFollowSheet(kind: "following") }
                        } label: {
                            statCell(value: "\(followingCount)", label: "Following")
                        }
                        .buttonStyle(.plain)

                        statCell(value: "\(totalLikes)", label: "Likes")
                    }
                    .padding(.vertical, 6)

                    // `+ Follow` / `✓ Following` (with rollback) + Inline `Message` + WebRTC `Call`
                    if userId > 0 && userId != SessionStore.shared.userId {
                        HStack(spacing: 10) {
                            Button {
                                Task { await toggleFollow() }
                            } label: {
                                Text(isFollowing ? "✓ Following" : "+ Follow")
                                    .font(.labelLarge)
                                    .foregroundStyle(isFollowing ? LipslayPalette.ink : .white)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 40)
                                    .background(isFollowing ? LipslayPalette.surface2 : LipslayPalette.coral)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)

                            Button {
                                Task { await openDirectMessage() }
                            } label: {
                                Label("Message", systemImage: "bubble.left.fill")
                                    .font(.labelLarge)
                                    .foregroundStyle(LipslayPalette.ink)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 40)
                                    .background(LipslayPalette.surface2)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)

                            Button {
                                Task { await startSocialVoiceCall() }
                            } label: {
                                Image(systemName: "phone.fill")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 40, height: 40)
                                    .background(LipslayPalette.emerald)
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 24)
                    }

                    if isExpert && !slug.isEmpty {
                        NavigationLink {
                            ExpertProfileView(
                                expertSummary: LipslayJSON([
                                    "id": userId,
                                    "user_id": userId,
                                    "name": name,
                                    "slug": slug,
                                    "city": city,
                                    "photo": photo,
                                    "role": roleBadge
                                ])
                            )
                        } label: {
                            HStack {
                                Image(systemName: "star.circle.fill")
                                Text("View Expert Storefront & Book Services")
                                    .fontWeight(.bold)
                            }
                            .font(.labelLarge)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(LipslayGradients.heroNavy)
                            .clipShape(Capsule())
                            .padding(.horizontal, 24)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 8)

                // 2 Tabs: Reels | Photos & Posts
                HStack(spacing: 0) {
                    tabButton(idx: 0, title: "🎬 Reels")
                    tabButton(idx: 1, title: "📸 Photos & Posts")
                }
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                .padding(.horizontal, 16)

                if isLoading && posts.isEmpty {
                    ProgressView().padding(.top, 32)
                } else if filteredPosts.isEmpty {
                    LipslayEmptyState(
                        icon: selectedTab == 0 ? "play.rectangle" : "photo.on.rectangle",
                        title: selectedTab == 0 ? "No Reels Published Yet" : "No Photo Posts Yet",
                        subtitle: "Published beauty looks and transformation reels will appear here."
                    )
                    .padding(.top, 24)
                } else {
                    LazyVGrid(columns: gridCols, spacing: 4) {
                        ForEach(filteredPosts) { post in
                            let isVid = selectedTab == 0
                            Button {
                                let targetUrl = post.mediaUrl.isEmpty ? post.thumbUrl : post.mediaUrl
                                guard !targetUrl.isEmpty else { return }
                                previewItem = SocialMediaPreviewItem(
                                    url: targetUrl,
                                    title: post.caption.isEmpty ? (name.isEmpty ? "Creator Post" : name) : post.caption,
                                    isVideo: isVid
                                )
                            } label: {
                                ZStack(alignment: .bottomLeading) {
                                    LipslayAsyncImage(path: post.thumbUrl.isEmpty ? post.mediaUrl : post.thumbUrl)
                                        .frame(height: 165)
                                        .frame(maxWidth: .infinity)
                                        .clipped()
                                    HStack(spacing: 4) {
                                        if isVid {
                                            Image(systemName: "play.fill").font(.caption2)
                                            Text("\(max(post.viewCount, post.likeCount))").font(.caption2.weight(.bold))
                                        } else {
                                            Image(systemName: "heart.fill").font(.caption2)
                                            Text("\(post.likeCount)").font(.caption2.weight(.bold))
                                        }
                                    }
                                    .foregroundStyle(.white)
                                    .padding(6)
                                }
                                .background(LipslayPalette.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                }
            }
            .padding(.bottom, 24)
        }
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .navigationTitle(name.isEmpty ? "Creator Profile" : name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if userId > 0 && userId != SessionStore.shared.userId {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            showReportSheet = true
                        } label: {
                            Label("Report User", systemImage: "flag.fill")
                        }
                        Button(role: .destructive) {
                            Task { await blockUser() }
                        } label: {
                            Label("Block User", systemImage: "hand.raised.fill")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .disabled(isBlocking)
                }
            }
        }
        .sheet(isPresented: $showReportSheet) {
            ReportUserSheetView(
                reportedUserId: userId,
                reportedName: name.isEmpty ? (initialName.isEmpty ? "User" : initialName) : name
            )
        }
        .alert("User Blocked", isPresented: $showBlockSuccessAlert) {
            Button("OK") { dismiss() }
        } message: {
            Text("\(name.isEmpty ? (initialName.isEmpty ? "This user" : initialName) : name) has been blocked and their content will be hidden.")
        }
        .alert("Unable to Block User", isPresented: Binding(
            get: { blockErrorMessage != nil },
            set: { if !$0 { blockErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { blockErrorMessage = nil }
        } message: {
            Text(blockErrorMessage ?? "")
        }
        .navigationDestination(isPresented: $navigateToChat) {
            if let conv = openedConversation {
                ChatThreadView(conversation: conv)
            }
        }
        .sheet(isPresented: Binding(get: { showFollowListKind != nil }, set: { if !$0 { showFollowListKind = nil } })) {
            NavigationStack {
                List(followUsers) { u in
                    NavigationLink {
                        UserSocialProfileView(userId: u.id, initialName: u.name)
                    } label: {
                        HStack(spacing: 12) {
                            LipslayAsyncImage(path: u.avatar)
                                .frame(width: 42, height: 42)
                                .clipShape(Circle())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(u.name).font(.bodyMedium.weight(.semibold))
                                if !u.handle.isEmpty {
                                    Text("@\(u.handle)").font(.caption).foregroundStyle(LipslayPalette.mute)
                                }
                            }
                        }
                    }
                }
                .navigationTitle((showFollowListKind ?? "followers").capitalized)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { showFollowListKind = nil }
                    }
                }
            }
        }
        .fullScreenCover(item: $previewItem) { item in
            SocialMediaPreviewSheet(item: item)
        }
        .task {
            await loadSocialProfile()
        }
    }

    private func statCell(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.titleMedium).foregroundStyle(LipslayPalette.ink)
            Text(label).font(.caption2).foregroundStyle(LipslayPalette.mute)
        }
    }

    private func tabButton(idx: Int, title: String) -> some View {
        let active = selectedTab == idx
        return Button {
            selectedTab = idx
        } label: {
            Text(title)
                .font(.labelLarge)
                .foregroundStyle(active ? .white : LipslayPalette.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background(active ? LipslayPalette.coral : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
        }
        .buttonStyle(.plain)
    }

    private func loadSocialProfile() async {
        guard userId > 0 else { return }
        isLoading = true
        defer { isLoading = false }
        guard let res = try? await api.get("/discover/creator/\(userId)/profile") else { return }
        let p = res.json("profile").object != nil ? res.json("profile") : res
        name = p.string("name", default: initialName)
        handle = p.string("handle")
        roleBadge = p.string("role_badge", default: p.string("role"))
        bio = ApiClient.stripHTML(p.string("bio"))
        photo = p.string("photo", default: p.string("avatar"))
        isExpert = p.bool("is_expert") || !p.string("slug").isEmpty
        city = p.string("city", default: "dubai")
        slug = p.string("slug")
        isFollowing = p.bool("is_following")
        followersCount = p.int("followers_count")
        followingCount = p.int("following_count")
        totalLikes = p.int("total_likes")

        let items = res.jsonArray("items")
        posts = items.enumerated().map { idx, it in
            CreatorMediaPost(
                id: it.int("id", default: idx + 1),
                mediaUrl: it.string("media_url", default: it.string("url")),
                thumbUrl: it.string("thumb_url", default: it.string("thumbnail_url")),
                mediaType: it.string("media_type", default: "video"),
                caption: it.string("caption"),
                likeCount: it.int("like_count", default: it.int("likes_count")),
                viewCount: it.int("view_count", default: it.int("views_count")),
                commentCount: it.int("comment_count", default: it.int("comments_count"))
            )
        }
    }

    private func toggleFollow() async {
        guard SessionStore.shared.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return
        }
        let prevFollowing = isFollowing
        let prevCount = followersCount
        isFollowing.toggle()
        followersCount = max(0, followersCount + (isFollowing ? 1 : -1))
        do {
            if (try? await api.post("/chat/social-profile/\(userId)/follow", ["user_id": userId])) != nil {
                return
            }
            if (try? await api.post("/v1/users/\(userId)/follow", [:])) != nil {
                return
            }
            _ = try await api.post("/experts/\(userId)/follow", [:])
        } catch {
            // Rollback optimistic follow toggle on network/API failure
            isFollowing = prevFollowing
            followersCount = prevCount
        }
    }

    private func openFollowSheet(kind: String) async {
        showFollowListKind = kind
        let res = try? await api.get("/v1/chat/social-profile/\(userId)/\(kind)")
        let arr = res?.jsonArray("users").isEmpty == false ? (res?.jsonArray("users") ?? []) : (res?.jsonArray("data") ?? [])
        followUsers = arr.enumerated().map { idx, u in
            SocialFollowUserItem(
                id: u.int("id", default: idx + 1),
                name: u.string("name", default: "Lipslay Member"),
                handle: u.string("handle"),
                avatar: u.string("avatar", default: u.string("photo")),
                roleBadge: u.string("role_badge")
            )
        }
    }

    private func openDirectMessage() async {
        guard SessionStore.shared.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return
        }
        if let res = try? await api.post("/messenger/open-user", ["user_id": userId]) {
            let conv = res.json("conversation").object != nil ? res.json("conversation") : res
            openedConversation = conv
            navigateToChat = true
        } else if let res = try? await api.post("/messenger/open", ["user_id": userId, "staff_user_id": userId]) {
            let conv = res.json("conversation").object != nil ? res.json("conversation") : res
            openedConversation = conv
            navigateToChat = true
        }
    }

    private func blockUser() async {
        guard userId > 0, !isBlocking else { return }
        isBlocking = true
        defer { isBlocking = false }
        do {
            _ = try await api.post("/discover/users/\(userId)/block", [:])
            showBlockSuccessAlert = true
        } catch {
            blockErrorMessage = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    private func startSocialVoiceCall() async {
        guard SessionStore.shared.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return
        }
        guard userId > 0 else { return }
        if let res = try? await api.post("/messenger/open-user", ["user_id": userId]) {
            let conv = res.json("conversation").object != nil ? res.json("conversation") : res
            let cid = conv.int("id", default: conv.int("conversation_id"))
            let uuid = conv.string("uuid", default: "\(cid)")
            let peerName = name.isEmpty ? (initialName.isEmpty ? "Lipslay Member" : initialName) : name
            if cid > 0, let callRes = try? await api.post("/v1/chat/conversations/\(cid)/call", ["call_type": "audio"]) {
                let data = callRes.json("data").raw != nil ? callRes.json("data") : callRes
                let cs = CallSession.from(data, fallbackChatUuid: uuid, fallbackPeerName: peerName, currentUserId: SessionStore.shared.userId)
                CallCenter.shared.activeSession = cs
                return
            }
            if let callRes = try? await api.post("/messenger/calls", ["uuid": uuid, "video": false]) {
                let cs = CallSession.from(callRes, fallbackChatUuid: uuid, fallbackPeerName: peerName, currentUserId: SessionStore.shared.userId)
                CallCenter.shared.activeSession = cs
            }
        }
    }
}

// MARK: - 2. Luxury Saved UAE Addresses Screen (`SavedAddressesScreen.kt` Parity)

struct SavedAddressesView: View {
    var onSelect: ((LipslayJSON) -> Void)? = nil

    @ObservedObject private var locationService = LocationService.shared
    @State private var addresses: [LipslayJSON] = []
    @State private var editingId: Int? = nil
    @State private var labelInput = "Home"
    @State private var selectedCity = SessionStore.shared.selectedCityDisplayName
    @State private var areaInput = ""
    @State private var buildingInput = ""
    @State private var flatVillaInput = ""
    @State private var streetInput = ""
    @State private var landmarkInput = ""
    @State private var isDefault = true
    @State private var latValue: Double = 25.2048
    @State private var lngValue: Double = 55.2708
    @State private var isSaving = false
    @State private var isLocating = false
    @State private var deleteTargetId: Int?
    @State private var errorMessage: String?

    private let api = AppEnvironment.shared.api
    private let emirates = ["Dubai", "Abu Dhabi", "Sharjah", "Ajman", "Ras Al Khaimah", "Fujairah", "Umm Al Quwain"]

    static func formatFullAddress(_ addr: LipslayJSON) -> String {
        let raw = [
            addr.string("flat_villa", default: addr.string("flatVilla")),
            addr.string("building", default: addr.string("buildingName")),
            addr.string("street"),
            addr.string("landmark"),
            addr.string("area"),
            addr.string("address", default: addr.string("full_address")),
            addr.string("city")
        ]
        var seen: [String] = []
        for item in raw {
            for token in item.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !token.isEmpty && token.lowercased() != "null" {
                if !seen.contains(where: { $0.localizedCaseInsensitiveContains(token) || token.localizedCaseInsensitiveContains($0) }) {
                    seen.append(token)
                }
            }
        }
        return seen.joined(separator: ", ")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // GPS Quick Detect Banner
                Button {
                    Task { await fillFromCurrentGps() }
                } label: {
                    HStack(spacing: 12) {
                        if isLocating {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "location.fill")
                                .font(.title3)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Use Current GPS Location")
                                .font(.titleSmall)
                            Text("Auto-fill your UAE Emirate, neighborhood & street")
                                .font(.caption2)
                                .opacity(0.9)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                    .foregroundStyle(.white)
                    .padding(14)
                    .background(LipslayGradients.coralCta)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                }
                .buttonStyle(.plain)

                // Complete Address Form (Villa/Apt, Building, Street, Area, Landmark)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(editingId == nil ? "Add Complete Doorstep Address" : "Edit Saved Address")
                            .font(.titleMedium)
                            .foregroundStyle(LipslayPalette.ink)
                        Spacer()
                        if editingId != nil {
                            Button("Cancel Edit") { resetForm() }
                                .font(.caption.weight(.bold))
                                .foregroundStyle(LipslayPalette.danger)
                        }
                    }

                    Picker("Label", selection: $labelInput) {
                        Text("Home").tag("Home")
                        Text("Office").tag("Office")
                        Text("Partner").tag("Partner")
                        Text("Other").tag("Other")
                    }
                    .pickerStyle(.segmented)

                    Menu {
                        ForEach(emirates, id: \.self) { em in
                            Button(em) { selectedCity = em }
                        }
                    } label: {
                        HStack {
                            Text("Emirate: \(selectedCity)")
                                .font(.bodyMedium.weight(.semibold))
                                .foregroundStyle(LipslayPalette.ink)
                            Spacer()
                            Image(systemName: "chevron.down")
                                .foregroundStyle(LipslayPalette.mute)
                        }
                        .padding(12)
                        .background(LipslayPalette.pageBg)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                    }

                    addrField("Area / Community (e.g. Dubai Marina, JVC, Al Majaz)", text: $areaInput)
                    addrField("Building / Tower / Community Name", text: $buildingInput)
                    addrField("Apartment / Villa No. (e.g. Villa 14, Apt 804)", text: $flatVillaInput)
                    addrField("Street Name / Number", text: $streetInput)
                    addrField("Nearby Landmark / Gate Note (Optional)", text: $landmarkInput)

                    Toggle("Set as Default UAE Doorstep Address", isOn: $isDefault)
                        .font(.caption.weight(.semibold))
                        .tint(LipslayPalette.emerald)

                    LipslayPrimaryButton(
                        title: editingId == nil ? "Save Complete Address" : "Update Address",
                        icon: "checkmark.circle.fill",
                        busy: isSaving
                    ) {
                        Task { await saveAddress() }
                    }
                }
                .padding(16)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

                if let err = errorMessage, !err.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(LipslayPalette.danger)
                        Text(err)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LipslayPalette.danger)
                        Spacer()
                    }
                    .padding(12)
                    .background(LipslayPalette.danger.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                }

                // Saved Addresses List
                ForEach(Array(addresses.enumerated()), id: \.offset) { _, addr in
                    let id = addr.int("id")
                    let isDef = addr.bool("is_default")
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Image(systemName: "mappin.circle.fill")
                                .font(.title3)
                                .foregroundStyle(LipslayPalette.coral)
                            Text(addr.string("label", default: "Home"))
                                .font(.titleSmall)
                                .foregroundStyle(LipslayPalette.ink)
                            if isDef {
                                Text("DEFAULT")
                                    .font(.system(size: 9, weight: .heavy))
                                    .foregroundStyle(LipslayPalette.emerald)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(LipslayPalette.emerald.opacity(0.15))
                                    .clipShape(Capsule())
                            }
                            Spacer()
                            if id > 0 {
                                Button {
                                    populateForEdit(addr)
                                } label: {
                                    Image(systemName: "pencil").foregroundStyle(LipslayPalette.navBlue)
                                }
                                .padding(.trailing, 6)

                                Button {
                                    deleteTargetId = id
                                } label: {
                                    Image(systemName: "trash").foregroundStyle(LipslayPalette.danger)
                                }
                            }
                        }

                        Text(Self.formatFullAddress(addr))
                            .font(.bodySmall)
                            .foregroundStyle(LipslayPalette.mute)

                        if let onSelect = onSelect {
                            Button {
                                onSelect(addr)
                            } label: {
                                Text("Deliver / Book Here")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 6)
                                    .background(LipslayPalette.navBlue)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(14)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                }
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .navigationTitle("Saved UAE Addresses")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Delete Saved Address?", isPresented: Binding(get: { deleteTargetId != nil }, set: { if !$0 { deleteTargetId = nil } })) {
            Button("Delete", role: .destructive) {
                if let target = deleteTargetId {
                    Task {
                        errorMessage = nil
                        do {
                            _ = try await api.delete("/account/addresses/\(target)")
                            await loadAddresses()
                        } catch {
                            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
                        }
                    }
                }
                deleteTargetId = nil
            }
            Button("Cancel", role: .cancel) { deleteTargetId = nil }
        }
        .task {
            await loadAddresses()
        }
    }

    private func addrField(_ placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .padding(12)
            .background(LipslayPalette.pageBg)
            .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
    }

    private func loadAddresses() async {
        guard SessionStore.shared.isLoggedIn else {
            addresses = []
            return
        }
        if let res = try? await api.get("/account/addresses") {
            addresses = res.jsonArray("addresses").isEmpty ? res.jsonArray("data") : res.jsonArray("addresses")
        }
    }

    private func fillFromCurrentGps() async {
        isLocating = true
        defer { isLocating = false }
        locationService.request()
        try? await Task.sleep(nanoseconds: 900_000_000)
        guard let coord = locationService.coordinate else { return }
        latValue = coord.lat
        lngValue = coord.lng
        let clLoc = CLLocation(latitude: coord.lat, longitude: coord.lng)
        if let placemarks = try? await CLGeocoder().reverseGeocodeLocation(clLoc), let pm = placemarks.first {
            if let subLoc = pm.subLocality, !subLoc.isEmpty { areaInput = subLoc }
            if let th = pm.thoroughfare, !th.isEmpty { streetInput = th }
            if let name = pm.name, !name.isEmpty, buildingInput.isEmpty { buildingInput = name }
            if let admin = pm.administrativeArea ?? pm.locality {
                for em in emirates where admin.localizedCaseInsensitiveContains(em) {
                    selectedCity = em
                    break
                }
            }
        }
    }

    private func populateForEdit(_ addr: LipslayJSON) {
        editingId = addr.int("id")
        labelInput = addr.string("label", default: "Home")
        selectedCity = addr.string("city", default: selectedCity)
        areaInput = addr.string("area")
        buildingInput = addr.string("building", default: addr.string("buildingName"))
        flatVillaInput = addr.string("flat_villa", default: addr.string("flatVilla"))
        streetInput = addr.string("street")
        landmarkInput = addr.string("landmark")
        isDefault = addr.bool("is_default")
    }

    private func resetForm() {
        editingId = nil
        areaInput = ""
        buildingInput = ""
        flatVillaInput = ""
        streetInput = ""
        landmarkInput = ""
    }

    private func saveAddress() async {
        let combined = [flatVillaInput, buildingInput, streetInput, landmarkInput, areaInput, selectedCity]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        guard !combined.isEmpty else {
            errorMessage = "Please enter at least one address detail."
            return
        }

        isSaving = true
        errorMessage = nil
        defer { isSaving = false }

        let payload: [String: Any] = [
            "label": labelInput,
            "city": selectedCity,
            "area": areaInput,
            "building": buildingInput,
            "buildingName": buildingInput,
            "flat_villa": flatVillaInput,
            "flatVilla": flatVillaInput,
            "street": streetInput,
            "landmark": landmarkInput,
            "address": combined,
            "latitude": latValue,
            "longitude": lngValue,
            "is_default": isDefault
        ]

        do {
            if let eid = editingId, eid > 0 {
                _ = try await api.put("/account/addresses/\(eid)", payload)
            } else {
                _ = try await api.post("/account/addresses", payload)
            }
            resetForm()
            await loadAddresses()
        } catch {
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }
}

// MARK: - 3. Saved Experts & Portfolio Looks (`SavedScreen.kt` Parity)

struct SavedItemsView: View {
    @ObservedObject private var session = SessionStore.shared
    @State private var selectedTab: Int = 0 // 0 = Experts, 1 = Looks
    @State private var favoriteExperts: [LipslayJSON] = []
    @State private var savedLooks: [LipslayJSON] = []
    @State private var isLoading = false
    @State private var previewItem: SocialMediaPreviewItem?

    private let api = AppEnvironment.shared.api
    private let lookCols = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    private static func expertStableKey(_ exp: LipslayJSON) -> String {
        let sid = exp.int("staff_user_id", default: exp.int("user_id", default: exp.int("id")))
        if sid > 0 { return "exp_\(sid)" }
        let slug = exp.string("slug")
        if !slug.isEmpty { return "exp_\(slug)" }
        return "exp_\(exp.string("name", default: exp.string("title", default: "item")))"
    }

    private static func lookStableKey(_ look: LipslayJSON) -> String {
        let lid = look.int("id")
        if lid > 0 { return "look_\(lid)" }
        let key = look.string("media_key")
        if !key.isEmpty { return "look_\(key)" }
        let thumb = look.string("thumb", default: look.string("image", default: look.string("url")))
        return "look_\(thumb)"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                savedTabBtn(0, "❤️ Saved Experts (\(favoriteExperts.count))")
                savedTabBtn(1, "🔖 Saved Looks (\(savedLooks.count))")
            }
            .padding(6)
            .background(LipslayPalette.surface2)
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
            .padding(.horizontal, 16)
            .padding(.top, 8)

            ScrollView {
                if !session.isLoggedIn {
                    LipslayEmptyState(
                        icon: "person.crop.circle.badge.checkmark",
                        title: "Sign In to View Saved Items",
                        subtitle: "Sign in to bookmark your favorite specialists and portfolio looks across devices."
                    )
                    .padding(.top, 44)
                } else if isLoading && favoriteExperts.isEmpty && savedLooks.isEmpty {
                    ProgressView().padding(.top, 44)
                } else if selectedTab == 0 {
                    if favoriteExperts.isEmpty {
                        LipslayEmptyState(
                            icon: "heart",
                            title: "No Saved Specialists Yet",
                            subtitle: "Tap the heart icon on any specialist profile to bookmark them for 1-tap booking."
                        )
                        .padding(.top, 44)
                    } else {
                        LazyVStack(spacing: 12) {
                            ForEach(favoriteExperts, id: \.rawDescriptionKey) { exp in
                                let stableKey = Self.expertStableKey(exp)
                                HStack(spacing: 12) {
                                    NavigationLink {
                                        ExpertProfileView(expertSummary: exp)
                                    } label: {
                                        ExpertCard(item: exp)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .overlay(alignment: .topTrailing) {
                                    Button {
                                        let sid = exp.int("staff_user_id", default: exp.int("user_id", default: exp.int("id")))
                                        favoriteExperts.removeAll { Self.expertStableKey($0) == stableKey }
                                        Task {
                                            _ = try? await api.post("/experts/favorite", ["staff_user_id": sid])
                                        }
                                    } label: {
                                        Image(systemName: "heart.fill")
                                            .foregroundStyle(LipslayPalette.coral)
                                            .padding(10)
                                    }
                                }
                            }
                        }
                        .padding(16)
                    }
                } else {
                    if savedLooks.isEmpty {
                        LipslayEmptyState(
                            icon: "bookmark",
                            title: "No Saved Portfolio Looks",
                            subtitle: "Bookmark bridal makeup, nail art, and hair looks from specialist portfolios."
                        )
                        .padding(.top, 44)
                    } else {
                        LazyVGrid(columns: lookCols, spacing: 12) {
                            ForEach(savedLooks, id: \.rawDescriptionKey) { look in
                                let stableKey = Self.lookStableKey(look)
                                let thumb = look.string("thumb", default: look.string("image", default: look.string("url")))
                                let fullUrl = look.string("url", default: look.string("media_url", default: look.string("image", default: thumb)))
                                let caption = look.string("caption", default: "Saved Look")
                                let isVid = look.string("media_type").lowercased() == "video" || fullUrl.lowercased().hasSuffix(".mp4")
                                VStack(alignment: .leading, spacing: 6) {
                                    ZStack(alignment: .topTrailing) {
                                        Button {
                                            let previewUrl = fullUrl.isEmpty ? thumb : fullUrl
                                            guard !previewUrl.isEmpty else { return }
                                            previewItem = SocialMediaPreviewItem(
                                                url: previewUrl,
                                                title: caption,
                                                isVideo: isVid
                                            )
                                        } label: {
                                            ZStack(alignment: .bottomLeading) {
                                                LipslayAsyncImage(path: thumb)
                                                    .frame(height: 175)
                                                    .frame(maxWidth: .infinity)
                                                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                                                if isVid {
                                                    Image(systemName: "play.fill")
                                                        .font(.caption)
                                                        .foregroundStyle(.white)
                                                        .padding(8)
                                                }
                                            }
                                        }
                                        .buttonStyle(.plain)

                                        Button {
                                            let key = look.string("media_key", default: thumb)
                                            savedLooks.removeAll { Self.lookStableKey($0) == stableKey }
                                            Task {
                                                _ = try? await api.post("/portfolio/save", ["media_key": key, "thumb": thumb])
                                            }
                                        } label: {
                                            Image(systemName: "bookmark.fill")
                                                .foregroundStyle(LipslayPalette.coral)
                                                .padding(8)
                                                .background(.ultraThinMaterial)
                                                .clipShape(Circle())
                                                .padding(6)
                                        }
                                    }
                                    Text(caption)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(LipslayPalette.ink)
                                        .lineLimit(1)
                                }
                                .padding(8)
                                .background(LipslayPalette.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.md))
                            }
                        }
                        .padding(16)
                    }
                }
            }
        }
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .navigationTitle("Saved Experts & Looks")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $previewItem) { item in
            SocialMediaPreviewSheet(item: item)
        }
        .task {
            await loadSavedAll()
        }
    }

    private func savedTabBtn(_ idx: Int, _ title: String) -> some View {
        let active = selectedTab == idx
        return Button {
            selectedTab = idx
        } label: {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(active ? .white : LipslayPalette.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(active ? LipslayPalette.coral : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
        }
        .buttonStyle(.plain)
    }

    private func loadSavedAll() async {
        guard SessionStore.shared.isLoggedIn else {
            favoriteExperts = []
            savedLooks = []
            return
        }
        isLoading = true
        defer { isLoading = false }

        let expertPaths = ["/account/favorites", "/favorites", "/experts/saved"]
        for path in expertPaths {
            if let favRes = try? await api.get(path) {
                var arr = favRes.jsonArray("favorites")
                if arr.isEmpty { arr = favRes.jsonArray("experts") }
                if arr.isEmpty { arr = favRes.jsonArray("items") }
                if arr.isEmpty { arr = favRes.jsonArray("data") }
                favoriteExperts = arr
                if !arr.isEmpty || path == "/account/favorites" { break }
            }
        }

        let lookPaths = ["/account/saved-looks", "/portfolio/saved"]
        for path in lookPaths {
            if let lookRes = try? await api.get(path) {
                var arr = lookRes.jsonArray("items")
                if arr.isEmpty { arr = lookRes.jsonArray("saved_looks") }
                if arr.isEmpty { arr = lookRes.jsonArray("looks") }
                if arr.isEmpty { arr = lookRes.jsonArray("data") }
                savedLooks = arr
                if !arr.isEmpty || path == "/account/saved-looks" { break }
            }
        }
    }
}

private extension LipslayJSON {
    var rawDescriptionKey: String {
        let sid = int("staff_user_id", default: int("user_id", default: int("id")))
        if sid > 0 {
            return "id_\(sid)_\(string("media_key"))_\(string("slug"))"
        }
        let mk = string("media_key")
        if !mk.isEmpty { return "mk_\(mk)" }
        let th = string("thumb", default: string("image", default: string("url")))
        if !th.isEmpty { return "th_\(th)" }
        return "nm_\(string("name", default: string("title", default: string("caption"))))"
    }
}
