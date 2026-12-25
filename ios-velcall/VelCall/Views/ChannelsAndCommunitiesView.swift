import SwiftUI

public struct ChannelsAndCommunitiesView: View {
    @EnvironmentObject var store: VelCallStore
    @Environment(\.dismiss) private var dismiss

    public let showBackButton: Bool
    @State private var selectedMode: Mode = .channels
    @State private var searchText: String = ""
    @State private var showingCreateOptions: Bool = false
    @State private var showingCreateSheet: Bool = false
    @State private var createIsChannel: Bool = true

    public init(showBackButton: Bool = false) {
        self.showBackButton = showBackButton
    }

    enum Mode: Hashable {
        case channels
        case communities
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                AtelierGlassTopBar(palette: store.palette) {
                    HStack(spacing: 12) {
                        if showBackButton {
                            Button {
                                dismiss()
                            } label: {
                                Image(systemName: "chevron.left")
                                    .font(.headline)
                            }
                        }
                        Text(store.tr("channels"))
                            .font(.headline)
                        Spacer()
                        Button {
                            showingCreateOptions = true
                        } label: {
                            Image(systemName: "plus")
                                .font(.headline)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                }
                .confirmationDialog(store.tr("create_new"), isPresented: $showingCreateOptions, titleVisibility: .visible) {
                    Button(store.tr("new_channel")) {
                        createIsChannel = true
                        showingCreateSheet = true
                    }
                    Button(store.tr("new_community")) {
                        createIsChannel = false
                        showingCreateSheet = true
                    }
                    Button(store.tr("cancel"), role: .cancel) {}
                }
                .sheet(isPresented: $showingCreateSheet) {
                    CreateChannelOrCommunitySheet(isChannel: $createIsChannel)
                }

                AtelierPillSwitcher(selection: $selectedMode)
                    .padding(.horizontal)
                    .padding(.vertical, 8)

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(store.palette.textTertiary)
                    TextField(store.tr("search"), text: $searchText)
                        .textFieldStyle(.plain)
                        .foregroundColor(store.palette.textPrimary)
                }
                .padding(10)
                .background(store.palette.card)
                .cornerRadius(12)
                .padding(.horizontal)
                .padding(.bottom, 8)

                switch selectedMode {
                case .channels:
                    ChannelsList(searchText: searchText)
                case .communities:
                    CommunitiesList(searchText: searchText)
                }
            }
            .background(store.palette.bg.ignoresSafeArea())
        }
        .onAppear {
            Task {
                await store.refreshChannels()
            }
        }
    }
}

private struct AtelierPillSwitcher: View {
    @EnvironmentObject var store: VelCallStore
    @Binding var selection: ChannelsAndCommunitiesView.Mode

    var body: some View {
        HStack(spacing: 0) {
            ForEach([ChannelsAndCommunitiesView.Mode.channels, .communities], id: \.self) { mode in
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selection = mode
                    }
                } label: {
                    Text(mode == .channels ? store.tr("channels") : store.tr("communities"))
                        .font(.subheadline.weight(.semibold))
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .background(selection == mode ? store.palette.gold : Color.clear)
                        .foregroundColor(selection == mode ? store.palette.onGold : store.palette.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .background(store.palette.surface2)
        .clipShape(Capsule())
    }
}

private struct ChannelsList: View {
    @EnvironmentObject var store: VelCallStore
    let searchText: String

    var filteredChannels: [VCChannel] {
        if searchText.isEmpty { return store.channels }
        return store.channels.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            $0.handle.localizedCaseInsensitiveContains(searchText)
        }
    }

    var following: [VCChannel] {
        filteredChannels.filter { $0.isFollowing }
    }

    var discover: [VCChannel] {
        filteredChannels.filter { !$0.isFollowing }
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12, pinnedViews: [.sectionHeaders]) {
                if !following.isEmpty {
                    Section {
                        ForEach(following) { ch in
                            ChannelCard(channel: ch)
                        }
                    } header: {
                        Text(store.tr("following"))
                            .font(.headline)
                            .foregroundColor(store.palette.textPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal)
                            .padding(.vertical, 4)
                            .background(store.palette.bg.opacity(0.9))
                    }
                }
                if !discover.isEmpty {
                    Section {
                        ForEach(discover) { ch in
                            ChannelCard(channel: ch)
                        }
                    } header: {
                        Text(store.tr("discover"))
                            .font(.headline)
                            .foregroundColor(store.palette.textPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal)
                            .padding(.vertical, 4)
                            .background(store.palette.bg.opacity(0.9))
                    }
                }
            }
            .padding()
        }
    }
}

private struct ChannelCard: View {
    @EnvironmentObject var store: VelCallStore
    let channel: VCChannel
    @State private var isFollowToggling: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            NavigationLink {
                ChannelFeedDetailView(channelId: channel.id)
            } label: {
                HStack(spacing: 12) {
                    LuxuryAvatarView(
                        name: channel.name,
                        size: 48,
                        isOnline: false,
                        palette: store.palette,
                        userId: channel.id,
                        avatarUrl: nil,
                        hasRing: false,
                        ringSeen: false
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(channel.name)
                                .font(.headline)
                                .foregroundColor(store.palette.textPrimary)
                            if channel.isVerified {
                                Image(systemName: "checkmark.seal.fill")
                                    .foregroundColor(store.palette.gold)
                            }
                        }
                        Text(channel.handle.hasPrefix("@") ? channel.handle : "@\(channel.handle)")
                            .font(.subheadline)
                            .foregroundColor(store.palette.textSecondary)
                        Text(channel.description)
                            .font(.caption)
                            .foregroundColor(store.palette.textTertiary)
                            .lineLimit(2)
                    }
                    Spacer()
                    Text("\(channel.followersCount)")
                        .font(.caption.monospaced())
                        .foregroundColor(store.palette.textSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack {
                Spacer()
                Button {
                    VelCallHaptics.selection()
                    Task {
                        isFollowToggling = true
                        await store.toggleFollowChannel(channel)
                        isFollowToggling = false
                    }
                } label: {
                    Text(channel.isFollowing ? store.tr("following") : store.tr("follow"))
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .background(channel.isFollowing ? store.palette.goldSoft : store.palette.gold)
                        .foregroundColor(channel.isFollowing ? store.palette.goldInk : store.palette.onGold)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isFollowToggling)
            }
        }
        .padding()
        .background(store.palette.card)
        .cornerRadius(16)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(store.palette.hairline, lineWidth: 1)
        )
    }
}

private struct ChannelFeedDetailView: View {
    @EnvironmentObject var store: VelCallStore
    let channelId: Int
    @State private var draft: String = ""

    var channel: VCChannel? {
        store.channels.first(where: { $0.id == channelId })
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(spacing: 16) {
                    if let channel = channel {
                        ForEach(channel.posts) { post in
                            ChannelPostView(post: post, channelId: channelId, channel: channel)
                        }
                    }
                }
                .padding()
            }
            Divider()
                .overlay(store.palette.hairline)
            HStack(spacing: 8) {
                TextField(store.tr("message"), text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .foregroundColor(store.palette.textPrimary)
                Button {
                    guard let channel = channel, !draft.isEmpty else { return }
                    let text = draft
                    draft = ""
                    Task {
                        await store.postInChannel(channel, text: text)
                    }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundColor(store.palette.gold)
                }
                .disabled(draft.isEmpty)
            }
            .padding()
            .background(store.palette.bg)
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(channel?.name ?? "")
        .onAppear {
            Task {
                await store.refreshChannels()
            }
        }
    }
}

private struct ChannelPostView: View {
    @EnvironmentObject var store: VelCallStore
    let post: VCChannelPost
    let channelId: Int
    let channel: VCChannel

    private let emojis: [String] = ["❤️", "🔥", "👍", "🎉"]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(post.text)
                .font(.body)
                .foregroundColor(store.palette.textPrimary)
            if let mediaUrl = post.mediaUrl {
                TurboCachedImage(
                    urlString: mediaUrl,
                    placeholder: { Color.gray.opacity(0.2) }
                )
                .frame(height: 160)
                .cornerRadius(8)
            }
            HStack(spacing: 8) {
                ForEach(emojis, id: \.self) { emoji in
                    let count = post.reactions[emoji] ?? 0
                    Button {
                        store.reactInChannel(channelId: channelId, postId: post.id, emoji: emoji)
                    } label: {
                        HStack(spacing: 4) {
                            Text(emoji)
                            if count > 0 {
                                Text("\(count)")
                                    .font(.caption.monospaced())
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(post.myReaction == emoji ? store.palette.goldSoft : store.palette.surface2)
                        .foregroundColor(post.myReaction == emoji ? store.palette.goldInk : store.palette.textPrimary)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding()
        .background(store.palette.card)
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(store.palette.hairline, lineWidth: 1)
        )
    }
}

private struct CommunitiesList: View {
    @EnvironmentObject var store: VelCallStore
    let searchText: String

    var filteredCommunities: [VCCommunity] {
        if searchText.isEmpty { return store.communities }
        return store.communities.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            $0.description.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                ForEach(filteredCommunities) { comm in
                    CommunityCard(community: comm)
                }
            }
            .padding()
        }
    }
}

private struct CommunityCard: View {
    @EnvironmentObject var store: VelCallStore
    let community: VCCommunity

    var linkedConvs: [VCConversation] {
        store.conversations.filter { community.linkedGroupIds.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                LuxuryAvatarView(
                    name: community.name,
                    size: 48,
                    isOnline: false,
                    palette: store.palette,
                    userId: community.id,
                    avatarUrl: nil,
                    hasRing: false,
                    ringSeen: false
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(community.name)
                        .font(.headline)
                        .foregroundColor(store.palette.textPrimary)
                    Text(community.description)
                        .font(.caption)
                        .foregroundColor(store.palette.textTertiary)
                        .lineLimit(2)
                    Text("\(community.memberCount) \(store.tr("members"))")
                        .font(.caption.monospaced())
                        .foregroundColor(store.palette.textSecondary)
                }
                Spacer()
            }
            Divider()
                .overlay(store.palette.hairline)
            if !linkedConvs.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(store.tr("linked_groups"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(store.palette.textPrimary)
                    ForEach(linkedConvs) { conv in
                        NavigationLink {
                            ThreadView(conversation: conv)
                        } label: {
                            HStack {
                                Text(conv.title)
                                    .font(.subheadline)
                                    .foregroundColor(store.palette.textPrimary)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundColor(store.palette.textTertiary)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            Button {
                Task {
                    await store.startOrJoinGroupCall(code: nil, title: community.name, isVideo: true)
                }
            } label: {
                HStack {
                    Image(systemName: "video.fill")
                    Text(store.tr("start_community_room"))
                        .font(.subheadline.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(store.palette.gold)
                .foregroundColor(store.palette.onGold)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding()
        .background(store.palette.card)
        .cornerRadius(16)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(store.palette.hairline, lineWidth: 1)
        )
    }
}

private struct CreateChannelOrCommunitySheet: View {
    @EnvironmentObject var store: VelCallStore
    @Environment(\.dismiss) private var dismiss
    @Binding var isChannel: Bool

    @State private var name: String = ""
    @State private var description: String = ""
    @State private var selectedGroupIds: Set<Int> = []
    @State private var isSubmitting: Bool = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $isChannel) {
                    Text(store.tr("channel")).tag(true)
                    Text(store.tr("community")).tag(false)
                }
                .pickerStyle(.segmented)
                .padding()

                Form {
                    Section {
                        TextField(store.tr("name"), text: $name)
                            .foregroundColor(store.palette.textPrimary)
                        TextField(store.tr("description"), text: $description, axis: .vertical)
                            .lineLimit(3...6)
                            .foregroundColor(store.palette.textPrimary)
                    }

                    if !isChannel {
                        Section(store.tr("link_groups")) {
                            ForEach(store.conversations.filter { $0.isGroup }) { conv in
                                HStack {
                                    Text(conv.title)
                                        .foregroundColor(store.palette.textPrimary)
                                    Spacer()
                                    if selectedGroupIds.contains(conv.id) {
                                        Image(systemName: "checkmark")
                                            .foregroundColor(store.palette.gold)
                                    }
                                }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if selectedGroupIds.contains(conv.id) {
                                        selectedGroupIds.remove(conv.id)
                                    } else {
                                        selectedGroupIds.insert(conv.id)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .background(store.palette.bgGrouped.ignoresSafeArea())
            .navigationTitle(isChannel ? store.tr("new_channel") : store.tr("new_community"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(store.tr("cancel")) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(store.tr("create")) {
                        isSubmitting = true
                        Task {
                            if isChannel {
                                await store.createNewChannel(name: name, description: description)
                            } else {
                                store.createNewCommunity(name: name, description: description, groupIds: Array(selectedGroupIds))
                            }
                            isSubmitting = false
                            dismiss()
                        }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSubmitting)
                }
            }
        }
    }
}