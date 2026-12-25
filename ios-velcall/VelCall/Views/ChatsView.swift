import SwiftUI

public struct ChatsView: View {

    @EnvironmentObject private var store: VelCallStore
    @ObservedObject private var connectivity = VelCallConnectivityMonitor.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    public let groupsOnly: Bool

    @State private var searchText: String = ""
    @State private var filter: VCInboxFilter = .all
    @State private var didInitialLoad: Bool = false
    @State private var showNewConversation: Bool = false
    @State private var showArchivedSheet: Bool = false
    @State private var showBroadcastSheet: Bool = false
    @State private var showPINPrompt: Bool = false
    @State private var pinInput: String = ""
    @State private var ipadSelectedConversation: VCConversation? = nil
    @State private var customLists: [VCCustomChatList] = VelCallCustomChatListsStore.load()
    @State private var activeCustomListId: String? = nil
    @State private var showCustomListsSheet: Bool = false

    public init(groupsOnly: Bool = false) {
        self.groupsOnly = groupsOnly
    }

    private var palette: VelCallPalette {
        VelCallPalette(isDark: colorScheme == .dark)
    }

    // MARK: - Derived data

    private var scopedConversations: [VCConversation] {
        var list = store.conversations.filter { !$0.isArchived }
        if groupsOnly {
            list = list.filter { $0.isGroup }
        }
        return list
    }

    private var lockedConversations: [VCConversation] {
        store.conversations.filter { $0.isLocked && !$0.isArchived }
    }

    private var archivedConversations: [VCConversation] {
        store.conversations.filter { $0.isArchived }
    }

    private var globalMatchedMessages: [(conv: VCConversation, msg: VCMessage)] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard q.count >= 2 else { return [] }
        var hits: [(conv: VCConversation, msg: VCMessage)] = []
        for conv in scopedConversations where !conv.isLocked {
            let msgs = store.messagesByConversation[conv.id] ?? []
            for m in msgs.reversed() where m.text.lowercased().contains(q) {
                hits.append((conv, m))
                if hits.count >= 10 { return hits }
            }
        }
        return hits
    }

    private var displayedConversations: [VCConversation] {
        var list = scopedConversations
        if !groupsOnly {
            if filter == .locked {
                list = list.filter { $0.isLocked }
            } else {
                list = list.filter { !$0.isLocked }
            }
            if filter == .unread {
                list = list.filter { $0.unreadCount > 0 }
            }
            if filter == .favourites {
                list = list.filter { $0.isFavourite }
            }
            if filter == .groups {
                list = list.filter { $0.isGroup }
            }
            if let cidListId = activeCustomListId,
               let custom = customLists.first(where: { $0.id == cidListId }) {
                let idSet = Set(custom.conversationIds)
                list = list.filter { idSet.contains($0.id) }
            }
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            list = list.filter {
                $0.title.lowercased().contains(q) || $0.lastMessage.lowercased().contains(q)
            }
        }
        return list.sorted { a, b in
            if a.isPinned != b.isPinned { return a.isPinned }
            return a.lastMessageAt > b.lastMessageAt
        }
    }

    private var activeStatusRings: [VCStatusRing] {
        store.statusRings.filter { !$0.isMine && !$0.isMuted }
    }

    private var favouriteConversations: [VCConversation] {
        store.conversations.filter { $0.isFavourite && !$0.isArchived }
    }

    private var myStatusRing: VCStatusRing? {
        store.statusRings.first(where: { $0.isMine })
    }

    private var hasMyUnseen: Bool {
        myStatusRing?.hasUnseen ?? false
    }

    private var matchesSecretCode: Bool {
        guard let secret = store.prefs.lockedChatsSecretCode?.trimmingCharacters(in: .whitespacesAndNewlines),
              !secret.isEmpty else {
            return false
        }
        return searchText.trimmingCharacters(in: .whitespacesAndNewlines) == secret
    }

    private var showsLockedRow: Bool {
        if matchesSecretCode && !lockedConversations.isEmpty { return true }
        if store.prefs.hideLockedChatsFolder == true { return false }
        return !groupsOnly && filter != .locked && !lockedConversations.isEmpty
    }

    private var showsArchivedRow: Bool {
        !groupsOnly && filter == .all && !archivedConversations.isEmpty
    }

    // MARK: - Body

    public var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                HStack(spacing: 0) {
                    NavigationStack {
                        inboxPaneBody
                    }
                    .frame(width: 375)

                    Rectangle()
                        .fill(palette.hairline)
                        .frame(width: 0.5)
                        .ignoresSafeArea()

                    NavigationStack {
                        if let selected = ipadSelectedConversation ?? displayedConversations.first {
                            ThreadView(conversation: selected)
                                .id(selected.id)
                        } else {
                            ZStack {
                                palette.bg.ignoresSafeArea()
                                VStack(spacing: 12) {
                                    AtelierWaveMark()
                                    Text(store.tr("chats"))
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundColor(palette.textPrimary)
                                    Text(store.tr("encryption_active"))
                                        .font(.system(size: 13))
                                        .foregroundColor(palette.textSecondary)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                NavigationStack {
                    inboxPaneBody
                }
            }
        }
    }

    private var inboxPaneBody: some View {
        ZStack(alignment: .bottomTrailing) {
            palette.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                if !connectivity.isOnline || !store.pendingOutbox.isEmpty {
                    networkStatusBanner
                }
                listContent
            }
            fab
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showNewConversation) {
            NewConversationSheet(palette: palette)
                .environmentObject(store)
        }
        .sheet(isPresented: $showArchivedSheet) {
            ArchivedChatsSheetView(palette: palette)
                .environmentObject(store)
        }
        .sheet(isPresented: $showBroadcastSheet) {
            BroadcastListsSheetView(palette: palette)
                .environmentObject(store)
        }
        .sheet(isPresented: $showCustomListsSheet) {
            CustomChatListsManagerSheet(customLists: $customLists)
                .environmentObject(store)
        }
        .alert(store.tr("locked_chats"), isPresented: $showPINPrompt) {
            TextField(store.tr("pin"), text: $pinInput)
                .keyboardType(.numberPad)
            Button(store.tr("cancel"), role: .cancel) {
                pinInput = ""
            }
            Button(store.tr("unlock")) {
                submitPIN()
            }
        } message: {
            Text(store.tr("pin_prompt_message"))
        }
        .onChange(of: searchText) { _ in
            if matchesSecretCode && !lockedConversations.isEmpty {
                VelCallHaptics.success()
                filter = .locked
            }
        }
        .task {
            await initialLoad()
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        AtelierGlassTopBar(palette: palette) {
            HStack(spacing: 18) {
                Button {
                    Task { await store.markAllChatsRead() }
                } label: {
                    Text(store.tr("read_all"))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(palette.goldInk)
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)

                if !groupsOnly {
                    Button {
                        VelCallHaptics.selection()
                        showBroadcastSheet = true
                    } label: {
                        Image(systemName: "megaphone.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(palette.textPrimary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Broadcast lists")
                }

                Button {
                    quickVideoCall()
                } label: {
                    Image(systemName: "video.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(palette.gold)
                }
                .buttonStyle(.plain)

                Button {
                    showNewConversation = true
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(palette.textPrimary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var networkStatusBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: connectivity.isOnline ? "clock.arrow.circlepath" : "wifi.slash")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(palette.gold)
            Text(
                connectivity.isOnline
                    ? "Outbox: \(store.pendingOutbox.count) message\(store.pendingOutbox.count == 1 ? "" : "s") queued"
                    : "Waiting for network · Offline mode (cached chats ready)"
            )
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(palette.textPrimary)
            .lineLimit(1)
            Spacer()
            if connectivity.isOnline && !store.pendingOutbox.isEmpty {
                Button {
                    VelCallHaptics.light()
                    Task { await store.flushOfflineOutbox() }
                } label: {
                    Text("Send now")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(palette.onGold)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(palette.gold))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(palette.surface2)
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.hairline).frame(height: 0.5)
        }
    }

    // MARK: - List

    private var listContent: some View {
        List {
            titleRow
            searchRow
            if !groupsOnly {
                statusStripRow
                filterRow
            }
            if showsLockedRow {
                lockedRow
            }
            if showsArchivedRow {
                archivedRow
            }
            contentRows
            if !globalMatchedMessages.isEmpty {
                globalMessageMatchesSection
            }
            Color.clear
                .frame(height: 76)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(palette.bg)
        .refreshable {
            await store.refreshInbox()
        }
    }

    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(groupsOnly ? store.tr("groups") : store.tr("chats"))
                .font(.system(size: 26, weight: .bold))
                .foregroundColor(palette.textPrimary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 2)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private var searchRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(palette.textTertiary)
            TextField("", text: $searchText, prompt: Text(store.tr("search")).foregroundColor(palette.textTertiary))
                .font(.system(size: 15, weight: .regular))
                .foregroundColor(palette.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(palette.textTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 42)
        .background(Capsule().fill(palette.surface2))
        .overlay(Capsule().stroke(palette.hairline, lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    // MARK: - Status strip

    private var statusStripRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 12) {
                myStatusItem
                ForEach(activeStatusRings) { ring in
                    Button {
                        store.activeStatusViewerRing = ring
                    } label: {
                        stripItem(
                            name: ring.userName,
                            avatarUrl: ring.userAvatar,
                            userId: ring.userId,
                            hasRing: true,
                            ringSeen: !ring.hasUnseen
                        )
                    }
                    .buttonStyle(.plain)
                }
                ForEach(favouriteConversations) { conv in
                    NavigationLink {
                        ThreadView(conversation: conv)
                    } label: {
                        stripItem(
                            name: conv.title,
                            avatarUrl: conv.avatar,
                            userId: conv.peerId ?? conv.id,
                            hasRing: false,
                            ringSeen: true
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
        .frame(height: 92)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private var myStatusItem: some View {
        Button {
            openMyStatus()
        } label: {
            VStack(spacing: 6) {
                LuxuryAvatarView(
                    name: store.tr("my_status"),
                    size: 58,
                    isOnline: false,
                    palette: palette,
                    userId: 0,
                    avatarUrl: nil,
                    hasRing: true,
                    ringSeen: !hasMyUnseen
                )
                .overlay(alignment: .bottomTrailing) {
                    ZStack {
                        Circle()
                            .fill(palette.gold)
                            .frame(width: 20, height: 20)
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(Color.white)
                    }
                    .offset(x: 2, y: 2)
                }
                Text(store.tr("my_status"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(palette.textSecondary)
                    .lineLimit(1)
                    .frame(width: 68)
            }
        }
        .buttonStyle(.plain)
    }

    private func stripItem(name: String,
                           avatarUrl: String?,
                           userId: Int,
                           hasRing: Bool,
                           ringSeen: Bool) -> some View {
        VStack(spacing: 6) {
            LuxuryAvatarView(
                name: name,
                size: 58,
                isOnline: false,
                palette: palette,
                userId: userId,
                avatarUrl: avatarUrl,
                hasRing: hasRing,
                ringSeen: ringSeen
            )
            Text(name)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(palette.textSecondary)
                .lineLimit(1)
                .frame(width: 68)
        }
    }

    // MARK: - Filter chips

    private var visibleStandardFilters: [VCInboxFilter] {
        VCInboxFilter.allCases.filter { item in
            if item == .locked && store.prefs.hideLockedChatsFolder == true && !matchesSecretCode && filter != .locked {
                return false
            }
            return true
        }
    }

    private var filterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(visibleStandardFilters, id: \.self) { item in
                    filterChip(item)
                }
                ForEach(customLists) { custom in
                    let isCustomActive = (activeCustomListId == custom.id)
                    Button {
                        VelCallHaptics.selection()
                        activeCustomListId = isCustomActive ? nil : custom.id
                        filter = .all
                    } label: {
                        HStack(spacing: 5) {
                            Text(custom.name)
                                .font(.system(size: 13, weight: .semibold))
                            Text("\(custom.conversationIds.count)")
                                .font(.system(size: 11, weight: .bold).monospacedDigit())
                        }
                        .foregroundColor(isCustomActive ? palette.onGold : palette.textSecondary)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(Capsule().fill(isCustomActive ? palette.gold : palette.surface2))
                        .overlay(Capsule().stroke(isCustomActive ? Color.clear : palette.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    VelCallHaptics.selection()
                    showCustomListsSheet = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(palette.goldInk)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(palette.surface2))
                        .overlay(Circle().stroke(palette.hairline, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add custom chat list")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
        .frame(height: 46)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private func filterChip(_ item: VCInboxFilter) -> some View {
        let isActive = (filter == item && activeCustomListId == nil)
        let title = store.tr(item.rawValue)
        let count = filterCount(item)
        return Button {
            activeCustomListId = nil
            if item == .locked {
                requestUnlockLocked()
            } else {
                filter = item
            }
        } label: {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text("\(count)")
                    .font(.system(size: 12, weight: .bold).monospacedDigit())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill(isActive ? palette.onGold.opacity(0.16) : palette.bg.opacity(0.45))
                    )
            }
            .foregroundColor(isActive ? palette.onGold : palette.textSecondary)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(Capsule().fill(isActive ? palette.gold : palette.surface2))
            .overlay(
                Capsule().stroke(isActive ? Color.clear : palette.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func filterCount(_ item: VCInboxFilter) -> Int {
        let pool = scopedConversations
        if item == .all {
            return pool.filter { !$0.isLocked }.count
        }
        if item == .unread {
            return pool.filter { !$0.isLocked && $0.unreadCount > 0 }.count
        }
        if item == .favourites {
            return pool.filter { !$0.isLocked && $0.isFavourite }.count
        }
        if item == .groups {
            return pool.filter { !$0.isLocked && $0.isGroup }.count
        }
        return lockedConversations.count
    }

    // MARK: - Locked chats row

    private var lockedRow: some View {
        Button {
            requestUnlockLocked()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(palette.surface2)
                        .frame(width: 44, height: 44)
                    Image(systemName: "lock.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(palette.gold)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.tr("locked_chats"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(palette.textPrimary)
                    Text("\(lockedConversations.count)")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundColor(palette.textTertiary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(palette.textTertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private var archivedRow: some View {
        Button {
            VelCallHaptics.selection()
            showArchivedSheet = true
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(palette.surface2)
                        .frame(width: 44, height: 44)
                    Image(systemName: "archivebox.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(palette.gold)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.tr("archived_chats"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(palette.textPrimary)
                    Text("\(archivedConversations.count)")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundColor(palette.textTertiary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(palette.textTertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private var globalMessageMatchesSection: some View {
        let matches = globalMatchedMessages
        return VStack(alignment: .leading, spacing: 6) {
            Text("MESSAGES")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(palette.gold)
                .padding(.horizontal, 16)
                .padding(.top, 10)
            ForEach(matches.indices, id: \.self) { idx in
                let hit = matches[idx]
                NavigationLink(destination: ThreadView(conversation: hit.conv)) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(hit.conv.title)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(palette.textPrimary)
                            Spacer()
                            Text(formattedTimestamp(hit.msg.createdAt))
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                .foregroundColor(palette.textTertiary)
                        }
                        Text(hit.msg.text)
                            .font(.system(size: 12))
                            .foregroundColor(palette.textSecondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
            }
        }
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    // MARK: - Content rows

    @ViewBuilder
    private var contentRows: some View {
        if !didInitialLoad && store.conversations.isEmpty {
            ForEach(0..<6, id: \.self) { _ in
                shimmerRow
            }
        } else if displayedConversations.isEmpty {
            emptyStateRow
        } else {
            ForEach(displayedConversations) { conv in
                conversationRow(conv)
            }
        }
    }

    private var shimmerRow: some View {
        AtelierShimmerRow(palette: palette)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }

    private var emptyStateRow: some View {
        VStack(spacing: 14) {
            AtelierWaveMark()
            Text(emptyTitle)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(palette.textPrimary)
                .multilineTextAlignment(.center)
            Text(emptySubtitle)
                .font(.system(size: 13, weight: .regular))
                .foregroundColor(palette.textSecondary)
                .multilineTextAlignment(.center)
            Button {
                showNewConversation = true
            } label: {
                Text(groupsOnly ? store.tr("new_group") : store.tr("new_chat"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(palette.onGold)
                    .padding(.horizontal, 22)
                    .frame(height: 42)
                    .background(Capsule().fill(palette.gold))
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 32)
        .padding(.vertical, 36)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private var emptyTitle: String {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty { return store.tr("no_results") }
        if groupsOnly { return store.tr("no_groups_title") }
        if filter == .unread { return store.tr("no_unread_title") }
        return store.tr("no_chats_title")
    }

    private var emptySubtitle: String {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty { return store.tr("no_results_subtitle") }
        if groupsOnly { return store.tr("no_groups_subtitle") }
        return store.tr("no_chats_subtitle")
    }

    @ViewBuilder
    private func conversationRow(_ conv: VCConversation) -> some View {
        Group {
            if horizontalSizeClass == .regular {
                Button {
                    VelCallHaptics.selection()
                    ipadSelectedConversation = conv
                } label: {
                    conversationRowContent(conv)
                }
            } else {
                NavigationLink(destination: ThreadView(conversation: conv)) {
                    conversationRowContent(conv)
                }
            }
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                VelCallHaptics.selection()
                store.toggleMarkUnread(conv)
            } label: {
                Label(
                    conv.unreadCount > 0 ? store.tr("mark_read") : store.tr("mark_unread"),
                    systemImage: conv.unreadCount > 0 ? "envelope.open.fill" : "envelope.badge.fill"
                )
            }
            .tint(palette.blue)

            Button {
                Task { await store.togglePin(conv) }
            } label: {
                Label(store.tr("pin"), systemImage: "pin.fill")
            }
            .tint(palette.teal)

            Button {
                store.toggleFavourite(conv)
            } label: {
                Label(store.tr("favourite"), systemImage: "star.fill")
            }
            .tint(palette.gold)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button {
                store.toggleArchive(conv)
            } label: {
                Label(store.tr("archive"), systemImage: "archivebox.fill")
            }
            .tint(palette.blue)

            Button {
                store.toggleLockChat(conv)
            } label: {
                Label(store.tr("lock"), systemImage: "lock.fill")
            }
            .tint(palette.textSecondary)

            Button {
                store.toggleMute(conv)
            } label: {
                Label(store.tr("mute"), systemImage: "bell.slash.fill")
            }
            .tint(palette.pink)
        }
    }

    private func conversationRowContent(_ conv: VCConversation) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                LuxuryAvatarView(
                    name: conv.title,
                    size: 50,
                    isOnline: conv.isOnline,
                    palette: palette,
                    userId: conv.peerId ?? conv.id,
                    avatarUrl: conv.avatar,
                    hasRing: false,
                    ringSeen: true
                )
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(conv.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(palette.textPrimary)
                            .lineLimit(1)
                        if conv.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(palette.gold)
                        }
                        if conv.isMuted {
                            Image(systemName: "bell.slash.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(palette.textTertiary)
                        }
                        Spacer(minLength: 4)
                        Text(formattedTimestamp(conv.lastMessageAt))
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundColor(conv.unreadCount > 0 ? palette.goldInk : palette.textTertiary)
                    }
                    HStack(spacing: 8) {
                        if conv.isTyping {
                            Text(store.tr("typing"))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(palette.goldInk)
                                .lineLimit(1)
                        } else if let draft = store.draftByConv[conv.id], !draft.isEmpty {
                            HStack(spacing: 4) {
                                Text("\(store.tr("draft")):")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(palette.goldInk)
                                Text(draft)
                                    .font(.system(size: 13, weight: .regular))
                                    .foregroundColor(palette.textSecondary)
                                    .lineLimit(1)
                            }
                        } else {
                            Text(conv.lastMessage.isEmpty ? "\u{2014}" : conv.lastMessage)
                                .font(.system(size: 13, weight: .regular))
                                .foregroundColor(palette.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        if conv.unreadCount > 0 {
                            AtelierUnreadBadge(count: conv.unreadCount, hasMention: false, palette: palette)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            Rectangle()
                .fill(palette.hairline)
                .frame(height: 1)
                .padding(.leading, 78)
                .padding(.trailing, 16)
        }
        .contentShape(Rectangle())
    }

    // MARK: - FAB

    private var fab: some View {
        Button {
            showNewConversation = true
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(palette.gold)
                    .frame(width: 56, height: 56)
                    .shadow(color: Color.black.opacity(0.20), radius: 12, x: 0, y: 6)
                Image(systemName: "pencil")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(palette.onGold)
            }
        }
        .buttonStyle(.plain)
        .padding(.trailing, 16)
        .padding(.bottom, 16)
    }

    // MARK: - Actions

    private func initialLoad() async {
        await store.refreshInbox()
        if !groupsOnly {
            await store.refreshStatusFeed()
        }
        didInitialLoad = true
    }

    private func openMyStatus() {
        if let mine = myStatusRing, !mine.slides.isEmpty {
            store.activeStatusViewerRing = mine
        } else {
            store.showStatusHubSheet = true
        }
    }

    private func quickVideoCall() {
        if let conv = store.conversations.first(where: { !$0.isGroup && !$0.isArchived && $0.peerId != nil }) {
            Task { await store.startCall(conv: conv, video: true) }
        } else {
            showNewConversation = true
        }
    }

    private func requestUnlockLocked() {
        Task {
            let unlocked = await store.unlockLockedChatsWithBiometrics()
            if unlocked {
                filter = .locked
            } else {
                pinInput = ""
                showPINPrompt = true
            }
        }
    }

    private func submitPIN() {
        let pin = pinInput.trimmingCharacters(in: .whitespacesAndNewlines)
        pinInput = ""
        guard pin.count == 6 else {
            store.showToast(store.tr("pin_invalid"))
            return
        }
        Task {
            let valid = await store.verifyTwoStepGate(pin)
            if valid {
                filter = .locked
            } else {
                store.showToast(store.tr("pin_invalid"))
            }
        }
    }

    // MARK: - Timestamp formatting

    private static let isoFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let isoPlain: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static let timeOnlyFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "h:mm a"
        return formatter
    }()

    private static let weekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE"
        return formatter
    }()

    private static let shortDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "dd/MM/yy"
        return formatter
    }()

    private func formattedTimestamp(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        let parsed = Self.isoFractional.date(from: raw) ?? Self.isoPlain.date(from: raw)
        guard let date = parsed else { return raw }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return Self.timeOnlyFormatter.string(from: date)
        }
        if calendar.isDateInYesterday(date) {
            return Self.weekdayFormatter.string(from: date)
        }
        return Self.shortDateFormatter.string(from: date)
    }
}

// MARK: - New Conversation Sheet

struct NewConversationSheet: View {

    @EnvironmentObject private var store: VelCallStore
    @Environment(\.dismiss) private var dismiss

    let palette: VelCallPalette

    @State private var isGroupMode: Bool = false
    @State private var query: String = ""
    @State private var groupTitle: String = ""
    @State private var selectedIds: Set<Int> = []
    @State private var isWorking: Bool = false

    private var contacts: [VCUser] {
        store.syncedContacts
    }

    private var filteredContacts: [VCUser] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return contacts }
        return contacts.filter { user in
            let nameMatch = user.name.lowercased().contains(q)
            let phoneMatch = (user.phone ?? "").contains(q)
            return nameMatch || phoneMatch
        }
    }

    private var selectedMembers: [VCUser] {
        contacts.filter { selectedIds.contains($0.id) }
    }

    private var canCreateGroup: Bool {
        let trimmed = groupTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && !selectedMembers.isEmpty
    }

    var body: some View {
        NavigationStack {
            ZStack {
                palette.bg.ignoresSafeArea()
                VStack(spacing: 0) {
                    modeSwitch
                    if isGroupMode {
                        groupTitleField
                    }
                    searchField
                    contactsList
                }
            }
            .navigationTitle(store.tr("new_chat"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Text(store.tr("cancel"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(palette.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Group {
                        if isGroupMode {
                            Button {
                                createGroup()
                            } label: {
                                Text(store.tr("create"))
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(canCreateGroup ? palette.goldInk : palette.textTertiary)
                            }
                            .buttonStyle(.plain)
                            .disabled(!canCreateGroup || isWorking)
                        }
                    }
                }
            }
        }
        .task {
            await store.syncPhoneContacts()
        }
    }

    private var modeSwitch: some View {
        HStack(spacing: 6) {
            modeButton(title: store.tr("direct"), active: !isGroupMode) {
                isGroupMode = false
            }
            modeButton(title: store.tr("new_group"), active: isGroupMode) {
                isGroupMode = true
            }
        }
        .padding(4)
        .background(Capsule().fill(palette.surface2))
        .overlay(Capsule().stroke(palette.hairline, lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private func modeButton(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(active ? Color.white : palette.textSecondary)
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .background(Capsule().fill(active ? palette.gold : Color.clear))
        }
        .buttonStyle(.plain)
    }

    private var groupTitleField: some View {
        HStack(spacing: 8) {
            Image(systemName: "person.3.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(palette.gold)
            TextField(
                "",
                text: $groupTitle,
                prompt: Text(store.tr("group_name")).foregroundColor(palette.textTertiary)
            )
            .font(.system(size: 15, weight: .regular))
            .foregroundColor(palette.textPrimary)
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(Capsule().fill(palette.surface2))
        .overlay(Capsule().stroke(palette.hairline, lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(palette.textTertiary)
            TextField(
                "",
                text: $query,
                prompt: Text(store.tr("search_contacts")).foregroundColor(palette.textTertiary)
            )
            .font(.system(size: 15, weight: .regular))
            .foregroundColor(palette.textPrimary)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(palette.textTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 42)
        .background(Capsule().fill(palette.surface2))
        .overlay(Capsule().stroke(palette.hairline, lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    private var contactsList: some View {
        List {
            if filteredContacts.isEmpty {
                VStack(spacing: 10) {
                    AtelierWaveMark()
                    Text(store.tr("no_contacts"))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(palette.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 32)
                .padding(.vertical, 36)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            } else {
                ForEach(filteredContacts) { user in
                    Button {
                        handleTap(user)
                    } label: {
                        contactRow(user)
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(palette.bg)
    }

    private func contactRow(_ user: VCUser) -> some View {
        HStack(spacing: 12) {
            LuxuryAvatarView(
                name: user.name,
                size: 44,
                isOnline: user.isOnline,
                palette: palette,
                userId: user.id,
                avatarUrl: user.avatar,
                hasRing: false,
                ringSeen: true
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(user.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(palette.textPrimary)
                    .lineLimit(1)
                Text(user.about.isEmpty ? (user.phone ?? "") : user.about)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundColor(palette.textTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if isGroupMode {
                Image(systemName: selectedIds.contains(user.id) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(selectedIds.contains(user.id) ? palette.gold : palette.textTertiary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }

    private func handleTap(_ user: VCUser) {
        if isGroupMode {
            if selectedIds.contains(user.id) {
                selectedIds.remove(user.id)
            } else {
                selectedIds.insert(user.id)
            }
        } else {
            guard !isWorking else { return }
            isWorking = true
            Task {
                _ = await store.openOrCreateDirectChat(with: user)
                isWorking = false
                dismiss()
            }
        }
    }

    private func createGroup() {
        guard canCreateGroup, !isWorking else { return }
        isWorking = true
        let members = selectedMembers
        let title = groupTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            _ = await store.createNewGroupChat(title: title, members: members)
            isWorking = false
            dismiss()
        }
    }
}