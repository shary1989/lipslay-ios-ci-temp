import SwiftUI
import AVFoundation
import UIKit

// MARK: - 1. Floating Minimized Call Pill (Chat While on Active Voice/Video Call)

public struct MinimizedActiveCallPillView: View {
    @EnvironmentObject private var store: VelCallStore
    public let palette: VelCallPalette

    public init(palette: VelCallPalette) {
        self.palette = palette
    }

    private var titleText: String {
        if let call = store.activeCall {
            return call.peerName
        }
        if let room = store.activeGroupCall {
            return room.title
        }
        return "VelCall"
    }

    private var isVideo: Bool {
        store.activeCall?.isVideo ?? true
    }

    private var startedAt: Date {
        store.activeCall?.connectedAt ?? store.activeGroupCall?.startedAt ?? Date()
    }

    public var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(palette.gold)
                    .frame(width: 32, height: 32)
                Image(systemName: isVideo ? "video.fill" : "phone.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(palette.onGold)
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(titleText)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(palette.textPrimary)
                        .lineLimit(1)

                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        let sec = max(0, Int(ctx.date.timeIntervalSince(startedAt)))
                        Text(String(format: "%02d:%02d", sec / 60, sec % 60))
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(palette.gold)
                    }
                }
                Text(store.tr("tap_to_return_call"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(palette.textSecondary)
            }

            Spacer(minLength: 4)

            Button {
                VelCallHaptics.warning()
                Task {
                    if store.activeCall != nil {
                        await store.endActiveCall()
                    } else if store.activeGroupCall != nil {
                        await store.leaveActiveGroupCall()
                    }
                }
            } label: {
                Image(systemName: "phone.down.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(palette.danger))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            Capsule(style: .continuous)
                .fill(palette.card)
                .shadow(color: Color.black.opacity(0.28), radius: 14, y: 6)
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(palette.gold.opacity(0.75), lineWidth: 1)
        )
        .contentShape(Capsule())
        .onTapGesture {
            VelCallHaptics.selection()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                store.isCallMinimized = false
            }
        }
    }
}

// MARK: - 2. Biometric Face ID App Lock Curtain

public struct AppBiometricLockCurtainView: View {
    @EnvironmentObject private var store: VelCallStore
    public let palette: VelCallPalette

    public init(palette: VelCallPalette) {
        self.palette = palette
    }

    public var body: some View {
        ZStack {
            palette.bg.ignoresSafeArea()
            VStack(spacing: 20) {
                ZStack {
                    Circle()
                        .fill(palette.goldSoft)
                        .frame(width: 88, height: 88)
                    Image(systemName: "faceid")
                        .font(.system(size: 38, weight: .semibold))
                        .foregroundColor(palette.gold)
                }
                Text("VelCall Locked")
                    .font(.system(size: 24, weight: .bold, design: .serif))
                    .foregroundColor(palette.textPrimary)
                Text("Authenticate with Face ID or Passcode to open your private encrypted chats.")
                    .font(.system(size: 14))
                    .foregroundColor(palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)

                Button {
                    VelCallHaptics.medium()
                    Task { _ = await store.unlockAppWithBiometrics() }
                } label: {
                    Label("Unlock with Face ID", systemImage: "lock.open.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(palette.onGold)
                        .padding(.horizontal, 26)
                        .frame(height: 50)
                        .background(Capsule().fill(palette.gold))
                }
                .buttonStyle(.plain)
            }
        }
        .task {
            _ = await store.unlockAppWithBiometrics()
        }
    }
}

// MARK: - 3. Archived Chats Folder Sheet

public struct ArchivedChatsSheetView: View {
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.dismiss) private var dismiss
    public let palette: VelCallPalette

    public init(palette: VelCallPalette) {
        self.palette = palette
    }

    private var archivedList: [VCConversation] {
        store.conversations.filter(\.isArchived)
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                palette.bg.ignoresSafeArea()
                if archivedList.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "archivebox")
                            .font(.system(size: 38))
                            .foregroundColor(palette.gold)
                        Text("No archived chats")
                            .font(.headline)
                            .foregroundColor(palette.textPrimary)
                        Text("Swipe left on any conversation to archive it quietly.")
                            .font(.caption)
                            .foregroundColor(palette.textSecondary)
                    }
                } else {
                    List {
                        ForEach(archivedList) { conv in
                            NavigationLink {
                                ThreadView(conversation: conv)
                            } label: {
                                HStack(spacing: 12) {
                                    LuxuryAvatarView(
                                        name: conv.title,
                                        size: 46,
                                        isOnline: conv.isOnline,
                                        palette: palette,
                                        userId: conv.peerId ?? conv.id,
                                        avatarUrl: conv.avatar,
                                        hasRing: false,
                                        ringSeen: true
                                    )
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(conv.title)
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundColor(palette.textPrimary)
                                        Text(conv.lastMessage.isEmpty ? "—" : conv.lastMessage)
                                            .font(.system(size: 13))
                                            .foregroundColor(palette.textSecondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                }
                            }
                            .listRowBackground(palette.card)
                            .swipeActions(edge: .trailing) {
                                Button {
                                    VelCallHaptics.light()
                                    store.toggleArchive(conv)
                                } label: {
                                    Label(store.tr("unarchive"), systemImage: "tray.and.arrow.up.fill")
                                }
                                .tint(palette.gold)
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle(store.tr("archived_chats"))
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(store.tr("done")) { dismiss() }
                }
            }
            .onAppear {
                adminOnlyGroupMessages = UserDefaults.standard.bool(forKey: "velcall.group.adminonly.\(liveConv.id)")
            }
            .sheet(isPresented: $showAddGroupMembers) {
                addGroupMembersSheet
            }
        }
    }

    private var groupInviteURL: String {
        "https://velcall.com/call/grp-\(liveConv.id)"
    }

    private var groupMembersList: [VCUser] {
        var base: [VCUser] = []
        if let me = store.currentUser {
            base.append(VCUser(id: me.id, name: "\(me.name) (You · Admin)", phone: me.phone, avatar: me.avatar, isOnline: true))
        }
        let extra = store.groupExtraMembers(for: liveConv.id)
        for u in extra where !base.contains(where: { $0.id == u.id }) {
            base.append(u)
        }
        return base
    }

    private var groupManagementSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Group Invite Link & Members (\(groupMembersList.count))")
                    .font(.subheadline.bold())
                    .foregroundColor(palette.textPrimary)
                Spacer()
                Button {
                    VelCallHaptics.selection()
                    showAddGroupMembers = true
                } label: {
                    Label("Add", systemImage: "person.badge.plus")
                        .font(.caption.bold())
                        .foregroundColor(palette.onGold)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(palette.gold))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                Image(systemName: "link")
                    .foregroundColor(palette.gold)
                Text(groupInviteURL)
                    .font(.caption.monospaced())
                    .foregroundColor(palette.textSecondary)
                    .lineLimit(1)
                Spacer()
                Button {
                    UIPasteboard.general.string = groupInviteURL
                    store.showToast("Group invite link copied")
                } label: {
                    Text("Copy")
                        .font(.caption.bold())
                        .foregroundColor(palette.goldInk)
                }
                .buttonStyle(.plain)
                ShareLink(item: groupInviteURL) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.caption.bold())
                        .foregroundColor(palette.gold)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12).fill(palette.surface2))

            Toggle(
                isOn: Binding(
                    get: { adminOnlyGroupMessages },
                    set: { val in
                        adminOnlyGroupMessages = val
                        UserDefaults.standard.set(val, forKey: "velcall.group.adminonly.\(liveConv.id)")
                        store.showToast(val ? "Only admins can send messages" : "All members can send messages")
                    }
                )
            ) {
                Label("Only Admins Can Send", systemImage: "shield.lefthalf.filled")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(palette.textPrimary)
            }
            .tint(palette.gold)

            ForEach(groupMembersList) { member in
                HStack(spacing: 10) {
                    LuxuryAvatarView(
                        name: member.name,
                        size: 34,
                        isOnline: member.isOnline,
                        palette: palette,
                        userId: member.id,
                        avatarUrl: member.avatar,
                        hasRing: false,
                        ringSeen: true
                    )
                    Text(member.name)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(palette.textPrimary)
                    Spacer()
                    if member.id == store.currentUser?.id {
                        Text("Admin")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(palette.goldInk)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(palette.goldSoft))
                    }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18).fill(palette.card))
        .padding(.horizontal, 16)
    }

    private var addGroupMembersSheet: some View {
        let candidates = store.syncedContacts.isEmpty
            ? store.conversations.compactMap { c -> VCUser? in
                guard !c.isGroup, let pid = c.peerId else { return nil }
                return VCUser(id: pid, name: c.title, phone: c.peerPhone, avatar: c.avatar, isOnline: c.isOnline)
            }
            : store.syncedContacts
        return NavigationStack {
            List(candidates) { user in
                Button {
                    if selectedNewMemberIds.contains(user.id) {
                        selectedNewMemberIds.remove(user.id)
                    } else {
                        selectedNewMemberIds.insert(user.id)
                    }
                } label: {
                    HStack {
                        Text(user.name)
                            .foregroundColor(palette.textPrimary)
                        Spacer()
                        Image(systemName: selectedNewMemberIds.contains(user.id) ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(selectedNewMemberIds.contains(user.id) ? palette.gold : palette.textTertiary)
                    }
                }
            }
            .navigationTitle("Add Group Members")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { showAddGroupMembers = false }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Add (\(selectedNewMemberIds.count))") {
                        let chosen = candidates.filter { selectedNewMemberIds.contains($0.id) }
                        store.addMembersToGroup(conversationId: liveConv.id, users: chosen)
                        selectedNewMemberIds.removeAll()
                        showAddGroupMembers = false
                    }
                    .disabled(selectedNewMemberIds.isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - 4. Broadcast Lists Sheet (WhatsApp 1-to-Many Private Fan-Out)

public struct BroadcastListsSheetView: View {
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.dismiss) private var dismiss
    public let palette: VelCallPalette

    @State private var showCreate = false
    @State private var listName = ""
    @State private var selectedUserIds: Set<Int> = []
    @State private var activeBroadcast: VCBroadcastList?
    @State private var broadcastMessage = ""
    @State private var isSending = false

    public init(palette: VelCallPalette) {
        self.palette = palette
    }

    private var candidateUsers: [VCUser] {
        if !store.syncedContacts.isEmpty {
            return store.syncedContacts
        }
        return store.conversations.compactMap { c -> VCUser? in
            guard !c.isGroup, let pid = c.peerId else { return nil }
            return VCUser(id: pid, name: c.title, phone: c.peerPhone, avatar: c.avatar, isOnline: c.isOnline)
        }
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                palette.bg.ignoresSafeArea()
                if store.broadcastLists.isEmpty && !showCreate {
                    VStack(spacing: 14) {
                        ZStack {
                            Circle().fill(palette.goldSoft).frame(width: 72, height: 72)
                            Image(systemName: "megaphone.fill")
                                .font(.system(size: 28, weight: .semibold))
                                .foregroundColor(palette.gold)
                        }
                        Text(store.tr("broadcast_lists"))
                            .font(.title3.bold())
                            .foregroundColor(palette.textPrimary)
                        Text("Send a private 1-to-1 encrypted message to multiple contacts at once.")
                            .font(.footnote)
                            .foregroundColor(palette.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                        Button {
                            showCreate = true
                        } label: {
                            Label("New Broadcast List", systemImage: "plus")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(palette.onGold)
                                .padding(.horizontal, 20)
                                .frame(height: 44)
                                .background(Capsule().fill(palette.gold))
                        }
                        .buttonStyle(.plain)
                    }
                } else if showCreate {
                    createBroadcastForm
                } else {
                    List {
                        ForEach(store.broadcastLists) { item in
                            Button {
                                activeBroadcast = item
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Image(systemName: "megaphone.fill")
                                            .foregroundColor(palette.gold)
                                        Text(item.name)
                                            .font(.headline)
                                            .foregroundColor(palette.textPrimary)
                                        Spacer()
                                        Text("\(item.recipientIds.count) recipients")
                                            .font(.caption)
                                            .foregroundColor(palette.textSecondary)
                                    }
                                    Text(item.recipientNames.joined(separator: ", "))
                                        .font(.caption)
                                        .foregroundColor(palette.textTertiary)
                                        .lineLimit(1)
                                    if !item.lastBroadcastText.isEmpty {
                                        Text("Last: \(item.lastBroadcastText)")
                                            .font(.caption2)
                                            .foregroundColor(palette.goldInk)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                            .listRowBackground(palette.card)
                            .swipeActions {
                                Button(role: .destructive) {
                                    store.deleteBroadcastList(item.id)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .navigationTitle(store.tr("broadcast_lists"))
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(store.tr("done")) { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if !showCreate {
                        Button {
                            showCreate = true
                        } label: {
                            Image(systemName: "plus")
                        }
                    }
                }
            }
            .sheet(item: $activeBroadcast) { bcast in
                NavigationStack {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Recipients (\(bcast.recipientIds.count)): \(bcast.recipientNames.joined(separator: ", "))")
                            .font(.caption)
                            .foregroundColor(palette.textSecondary)
                        TextField("Write broadcast message…", text: $broadcastMessage, axis: .vertical)
                            .lineLimit(3...7)
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 14).fill(palette.surface2))
                        Button {
                            isSending = true
                            let txt = broadcastMessage
                            Task {
                                await store.sendBroadcastMessage(list: bcast, text: txt)
                                isSending = false
                                broadcastMessage = ""
                                activeBroadcast = nil
                            }
                        } label: {
                            HStack {
                                if isSending { ProgressView().tint(palette.onGold) }
                                Text(isSending ? "Sending…" : "Send Broadcast")
                                    .font(.system(size: 15, weight: .semibold))
                            }
                            .foregroundColor(palette.onGold)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(Capsule().fill(palette.gold))
                        }
                        .buttonStyle(.plain)
                        .disabled(isSending || broadcastMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Spacer()
                    }
                    .padding()
                    .background(palette.bg.ignoresSafeArea())
                    .navigationTitle(bcast.name)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("Close") { activeBroadcast = nil }
                        }
                    }
                }
                .presentationDetents([.medium])
            }
        }
    }

    private var createBroadcastForm: some View {
        VStack(spacing: 12) {
            TextField("Broadcast list name (e.g. VIP Clients)", text: $listName)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12).fill(palette.surface2))
                .padding(.horizontal)
                .padding(.top, 8)

            if candidateUsers.isEmpty {
                Text("Connect contacts or start direct chats first to add broadcast recipients.")
                    .font(.caption)
                    .foregroundColor(palette.textSecondary)
                    .padding()
                Spacer()
            } else {
                List(candidateUsers) { user in
                    Button {
                        if selectedUserIds.contains(user.id) {
                            selectedUserIds.remove(user.id)
                        } else {
                            selectedUserIds.insert(user.id)
                        }
                    } label: {
                        HStack {
                            Text(user.name)
                                .foregroundColor(palette.textPrimary)
                            Spacer()
                            Image(systemName: selectedUserIds.contains(user.id) ? "checkmark.circle.fill" : "circle")
                                .foregroundColor(selectedUserIds.contains(user.id) ? palette.gold : palette.textTertiary)
                        }
                    }
                    .listRowBackground(palette.card)
                }
                .scrollContentBackground(.hidden)
            }

            HStack(spacing: 12) {
                Button("Cancel") {
                    showCreate = false
                    selectedUserIds.removeAll()
                    listName = ""
                }
                .foregroundColor(palette.textSecondary)

                Button {
                    let chosen = candidateUsers.filter { selectedUserIds.contains($0.id) }
                    store.createBroadcastList(name: listName, recipients: chosen)
                    selectedUserIds.removeAll()
                    listName = ""
                    showCreate = false
                } label: {
                    Text("Create (\(selectedUserIds.count))")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(palette.onGold)
                        .padding(.horizontal, 20)
                        .frame(height: 44)
                        .background(Capsule().fill(palette.gold))
                }
                .buttonStyle(.plain)
                .disabled(selectedUserIds.isEmpty)
            }
            .padding(.bottom, 16)
        }
    }
}

// MARK: - 5. WhatsApp Contact / Group Info + Media · Links · Docs Inspector

public struct ThreadContactInfoSheetView: View {
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.dismiss) private var dismiss
    public let conversation: VCConversation
    public let palette: VelCallPalette
    public let onTriggerSearch: () -> Void
    public let onOpenMediaURL: (String) -> Void
    public let onShowSafetyNumber: () -> Void
    public let onShowDisappearing: () -> Void
    public let onShowStarred: () -> Void

    @State private var mediaTab: Int = 0
    @State private var showAddGroupMembers: Bool = false
    @State private var selectedNewMemberIds: Set<Int> = []
    @State private var adminOnlyGroupMessages: Bool = false

    private let wallpaperChoices: [(name: String, hex: String)] = [
        ("Default", ""),
        ("Obsidian", "12141C"),
        ("Champagne", "221D15"),
        ("Midnight", "101B28"),
        ("Emerald", "0F1F1C"),
        ("Velvet", "21131B")
    ]

    public init(
        conversation: VCConversation,
        palette: VelCallPalette,
        onTriggerSearch: @escaping () -> Void,
        onOpenMediaURL: @escaping (String) -> Void,
        onShowSafetyNumber: @escaping () -> Void,
        onShowDisappearing: @escaping () -> Void,
        onShowStarred: @escaping () -> Void
    ) {
        self.conversation = conversation
        self.palette = palette
        self.onTriggerSearch = onTriggerSearch
        self.onOpenMediaURL = onOpenMediaURL
        self.onShowSafetyNumber = onShowSafetyNumber
        self.onShowDisappearing = onShowDisappearing
        self.onShowStarred = onShowStarred
    }

    private var messages: [VCMessage] {
        store.messagesByConversation[conversation.id] ?? []
    }

    private var mediaURLs: [String] {
        var urls: [String] = []
        for m in messages {
            if let a = m.attachmentUrl, !a.isEmpty, m.fileName == nil, m.voiceDurationSec == 0 {
                urls.append(a)
            }
            urls.append(contentsOf: m.mediaUrls)
        }
        return urls
    }

    private var extractedLinks: [String] {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        var links: [String] = []
        for m in messages where !m.text.isEmpty {
            let range = NSRange(m.text.startIndex..<m.text.endIndex, in: m.text)
            detector?.enumerateMatches(in: m.text, options: [], range: range) { match, _, _ in
                if let u = match?.url?.absoluteString {
                    links.append(u)
                }
            }
        }
        return links
    }

    private var documentMessages: [VCMessage] {
        messages.filter { $0.fileName != nil }
    }

    private var liveConv: VCConversation {
        store.conversations.first(where: { $0.id == conversation.id }) ?? conversation
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    // Hero header
                    VStack(spacing: 8) {
                        LuxuryAvatarView(
                            name: liveConv.title,
                            size: 86,
                            isOnline: liveConv.isOnline,
                            palette: palette,
                            userId: liveConv.peerId ?? liveConv.id,
                            avatarUrl: liveConv.avatar,
                            hasRing: false,
                            ringSeen: true
                        )
                        Text(liveConv.title)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(palette.textPrimary)
                        Text(liveConv.peerPhone ?? (liveConv.isGroup ? "Encrypted Group · ECDH P-256" : "Encrypted Direct Chat · ECDH P-256"))
                            .font(.caption)
                            .foregroundColor(palette.textSecondary)
                    }
                    .padding(.top, 8)

                    // 4 WhatsApp Quick Action Tiles
                    HStack(spacing: 10) {
                        quickActionTile(icon: "phone.fill", title: "Audio") {
                            dismiss()
                            Task { await store.startCall(conv: liveConv, video: false) }
                        }
                        quickActionTile(icon: "video.fill", title: "Video") {
                            dismiss()
                            Task { await store.startCall(conv: liveConv, video: true) }
                        }
                        quickActionTile(icon: "magnifyingglass", title: "Search") {
                            dismiss()
                            onTriggerSearch()
                        }
                        quickActionTile(icon: liveConv.isMuted ? "bell.slash.fill" : "bell.fill", title: liveConv.isMuted ? "Muted" : "Mute") {
                            VelCallHaptics.selection()
                            store.toggleMute(liveConv)
                        }
                    }
                    .padding(.horizontal, 16)

                    // Media, Links & Docs Card
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text(store.tr("media_links_docs"))
                                .font(.subheadline.bold())
                                .foregroundColor(palette.textPrimary)
                            Spacer()
                            Text("\(mediaURLs.count + extractedLinks.count + documentMessages.count)")
                                .font(.caption.monospacedDigit())
                                .foregroundColor(palette.gold)
                        }

                        Picker("Gallery", selection: $mediaTab) {
                            Text("Media (\(mediaURLs.count))").tag(0)
                            Text("Links (\(extractedLinks.count))").tag(1)
                            Text("Docs (\(documentMessages.count))").tag(2)
                        }
                        .pickerStyle(.segmented)

                        if mediaTab == 0 {
                            if mediaURLs.isEmpty {
                                Text("No shared photos or videos yet.")
                                    .font(.caption)
                                    .foregroundColor(palette.textTertiary)
                                    .padding(.vertical, 8)
                            } else {
                                let gridURLs = Array(mediaURLs.prefix(12))
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                                    ForEach(gridURLs.indices, id: \.self) { idx in
                                        let u = gridURLs[idx]
                                        Button {
                                            dismiss()
                                            onOpenMediaURL(u)
                                        } label: {
                                            TurboCachedImage(urlString: u) {
                                                RoundedRectangle(cornerRadius: 8).fill(palette.surface2)
                                            }
                                            .frame(height: 88)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        } else if mediaTab == 1 {
                            if extractedLinks.isEmpty {
                                Text("No links shared in this chat.")
                                    .font(.caption)
                                    .foregroundColor(palette.textTertiary)
                                    .padding(.vertical, 8)
                            } else {
                                ForEach(extractedLinks.prefix(10), id: \.self) { linkStr in
                                    if let u = URL(string: linkStr) {
                                        Link(destination: u) {
                                            HStack {
                                                Image(systemName: "link")
                                                    .foregroundColor(palette.gold)
                                                Text(linkStr)
                                                    .font(.caption)
                                                    .foregroundColor(palette.textPrimary)
                                                    .lineLimit(1)
                                                Spacer()
                                            }
                                            .padding(8)
                                            .background(RoundedRectangle(cornerRadius: 8).fill(palette.surface2))
                                        }
                                    }
                                }
                            }
                        } else {
                            if documentMessages.isEmpty {
                                Text("No documents shared in this chat.")
                                    .font(.caption)
                                    .foregroundColor(palette.textTertiary)
                                    .padding(.vertical, 8)
                            } else {
                                ForEach(documentMessages.prefix(10)) { doc in
                                    HStack {
                                        Image(systemName: "doc.fill")
                                            .foregroundColor(palette.gold)
                                        Text(doc.fileName ?? "Document")
                                            .font(.caption.weight(.medium))
                                            .foregroundColor(palette.textPrimary)
                                        Spacer()
                                        Text("\(doc.fileSizeBytes) B")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundColor(palette.textSecondary)
                                    }
                                    .padding(8)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(palette.surface2))
                                }
                            }
                        }
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 18).fill(palette.card))
                    .padding(.horizontal, 16)

                    // Per-Chat Wallpaper Tint Swatches
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Chat Wallpaper Theme")
                            .font(.subheadline.bold())
                            .foregroundColor(palette.textPrimary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                let currentHex = store.chatWallpaperHex(for: liveConv.id)
                                ForEach(wallpaperChoices, id: \.name) { item in
                                    Button {
                                        VelCallHaptics.selection()
                                        store.setChatWallpaper(conversationId: liveConv.id, hex: item.hex)
                                    } label: {
                                        VStack(spacing: 4) {
                                            Circle()
                                                .fill(item.hex.isEmpty ? palette.surface2 : Color(hexString: item.hex))
                                                .frame(width: 38, height: 38)
                                                .overlay(
                                                    Circle().stroke(currentHex == item.hex ? palette.gold : palette.hairline, lineWidth: currentHex == item.hex ? 2.5 : 1)
                                                )
                                            Text(item.name)
                                                .font(.system(size: 10, weight: .medium))
                                                .foregroundColor(palette.textSecondary)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 18).fill(palette.card))
                    .padding(.horizontal, 16)

                    // Security & Controls
                    if liveConv.isGroup {
                        groupManagementSection
                    }

                    VStack(spacing: 0) {
                        infoRow(icon: "star.fill", title: "Starred Messages", trailing: "\(messages.filter(\.isStarred).count)") {
                            dismiss()
                            onShowStarred()
                        }
                        Divider().overlay(palette.hairline)
                        infoRow(icon: "timer", title: "Disappearing Messages", trailing: liveConv.disappearingSeconds > 0 ? "On" : "Off") {
                            dismiss()
                            onShowDisappearing()
                        }
                        Divider().overlay(palette.hairline)
                        infoRow(icon: liveConv.isLocked ? "lock.fill" : "lock.open", title: "Chat Lock (Face ID)", trailing: liveConv.isLocked ? "Locked" : "Off") {
                            VelCallHaptics.selection()
                            store.toggleLockChat(liveConv)
                        }
                        Divider().overlay(palette.hairline)
                        infoRow(icon: "lock.shield.fill", title: "Encryption (60-Digit Safety Number)", trailing: "Verified") {
                            dismiss()
                            onShowSafetyNumber()
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 18).fill(palette.card))
                    .padding(.horizontal, 16)

                    // Moderation
                    VStack(spacing: 10) {
                        if liveConv.isGroup {
                            Button(role: .destructive) {
                                VelCallHaptics.warning()
                                store.exitGroupConversation(liveConv)
                                dismiss()
                            } label: {
                                Label("Exit Group", systemImage: "rectangle.portrait.and.arrow.right")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(palette.danger)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(RoundedRectangle(cornerRadius: 14).fill(palette.card))
                            }
                            .buttonStyle(.plain)
                        }

                        Button(role: .destructive) {
                            Task {
                                await store.blockConversation(liveConv)
                                dismiss()
                            }
                        } label: {
                            Label("Block \(liveConv.title)", systemImage: "hand.raised.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(palette.danger)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(RoundedRectangle(cornerRadius: 14).fill(palette.card))
                        }
                        .buttonStyle(.plain)

                        Button(role: .destructive) {
                            Task {
                                await store.reportMessage(conversationId: liveConv.id, messageId: nil, reason: "Reported from Contact Info")
                                dismiss()
                            }
                        } label: {
                            Label("Report \(liveConv.title)", systemImage: "flag.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(palette.danger)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(RoundedRectangle(cornerRadius: 14).fill(palette.card))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 28)
                }
            }
            .background(palette.bg.ignoresSafeArea())
            .navigationTitle(liveConv.isGroup ? store.tr("group_info") : store.tr("contact_info"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(store.tr("done")) { dismiss() }
                }
            }
            .onAppear {
                adminOnlyGroupMessages = UserDefaults.standard.bool(forKey: "velcall.group.adminonly.\(liveConv.id)")
            }
            .sheet(isPresented: $showAddGroupMembers) {
                addGroupMembersSheet
            }
        }
    }

    private var groupInviteURL: String {
        "https://velcall.com/call/grp-\(liveConv.id)"
    }

    private var groupMembersList: [VCUser] {
        var base: [VCUser] = []
        if let me = store.currentUser {
            base.append(VCUser(id: me.id, name: "\(me.name) (You · Admin)", phone: me.phone, avatar: me.avatar, isOnline: true))
        }
        let extra = store.groupExtraMembers(for: liveConv.id)
        for u in extra where !base.contains(where: { $0.id == u.id }) {
            base.append(u)
        }
        return base
    }

    private var groupManagementSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Group Invite Link & Members (\(groupMembersList.count))")
                    .font(.subheadline.bold())
                    .foregroundColor(palette.textPrimary)
                Spacer()
                Button {
                    VelCallHaptics.selection()
                    showAddGroupMembers = true
                } label: {
                    Label("Add", systemImage: "person.badge.plus")
                        .font(.caption.bold())
                        .foregroundColor(palette.onGold)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(palette.gold))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                Image(systemName: "link")
                    .foregroundColor(palette.gold)
                Text(groupInviteURL)
                    .font(.caption.monospaced())
                    .foregroundColor(palette.textSecondary)
                    .lineLimit(1)
                Spacer()
                Button {
                    UIPasteboard.general.string = groupInviteURL
                    store.showToast("Group invite link copied")
                } label: {
                    Text("Copy")
                        .font(.caption.bold())
                        .foregroundColor(palette.goldInk)
                }
                .buttonStyle(.plain)
                ShareLink(item: groupInviteURL) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.caption.bold())
                        .foregroundColor(palette.gold)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12).fill(palette.surface2))

            Toggle(
                isOn: Binding(
                    get: { adminOnlyGroupMessages },
                    set: { val in
                        adminOnlyGroupMessages = val
                        UserDefaults.standard.set(val, forKey: "velcall.group.adminonly.\(liveConv.id)")
                        store.showToast(val ? "Only admins can send messages" : "All members can send messages")
                    }
                )
            ) {
                Label("Only Admins Can Send", systemImage: "shield.lefthalf.filled")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(palette.textPrimary)
            }
            .tint(palette.gold)

            ForEach(groupMembersList) { member in
                HStack(spacing: 10) {
                    LuxuryAvatarView(
                        name: member.name,
                        size: 34,
                        isOnline: member.isOnline,
                        palette: palette,
                        userId: member.id,
                        avatarUrl: member.avatar,
                        hasRing: false,
                        ringSeen: true
                    )
                    Text(member.name)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(palette.textPrimary)
                    Spacer()
                    if member.id == store.currentUser?.id {
                        Text("Admin")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(palette.goldInk)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(palette.goldSoft))
                    }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18).fill(palette.card))
        .padding(.horizontal, 16)
    }

    private var addGroupMembersSheet: some View {
        let candidates = store.syncedContacts.isEmpty
            ? store.conversations.compactMap { c -> VCUser? in
                guard !c.isGroup, let pid = c.peerId else { return nil }
                return VCUser(id: pid, name: c.title, phone: c.peerPhone, avatar: c.avatar, isOnline: c.isOnline)
            }
            : store.syncedContacts
        return NavigationStack {
            List(candidates) { user in
                Button {
                    if selectedNewMemberIds.contains(user.id) {
                        selectedNewMemberIds.remove(user.id)
                    } else {
                        selectedNewMemberIds.insert(user.id)
                    }
                } label: {
                    HStack {
                        Text(user.name)
                            .foregroundColor(palette.textPrimary)
                        Spacer()
                        Image(systemName: selectedNewMemberIds.contains(user.id) ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(selectedNewMemberIds.contains(user.id) ? palette.gold : palette.textTertiary)
                    }
                }
            }
            .navigationTitle("Add Group Members")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { showAddGroupMembers = false }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Add (\(selectedNewMemberIds.count))") {
                        let chosen = candidates.filter { selectedNewMemberIds.contains($0.id) }
                        store.addMembersToGroup(conversationId: liveConv.id, users: chosen)
                        selectedNewMemberIds.removeAll()
                        showAddGroupMembers = false
                    }
                    .disabled(selectedNewMemberIds.isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func quickActionTile(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(palette.gold)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(palette.textPrimary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 14).fill(palette.card))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func infoRow(icon: String, title: String, trailing: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundColor(palette.gold)
                    .frame(width: 22)
                Text(title)
                    .font(.subheadline)
                    .foregroundColor(palette.textPrimary)
                Spacer()
                Text(trailing)
                    .font(.caption)
                    .foregroundColor(palette.textSecondary)
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundColor(palette.textTertiary)
            }
            .padding(14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 6. Schedule Call Sheet & Camera QR Scanner

public struct ScheduleCallSheetView: View {
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.dismiss) private var dismiss
    public let palette: VelCallPalette

    @State private var title: String = ""
    @State private var scheduledDate: Date = Date().addingTimeInterval(3600)
    @State private var isVideo: Bool = true
    @State private var isSaving: Bool = false

    public init(palette: VelCallPalette) {
        self.palette = palette
    }

    public var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                TextField("Call topic (e.g. Executive Standup)", text: $title)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(palette.surface2))

                DatePicker("Date & Time", selection: $scheduledDate, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    .foregroundColor(palette.textPrimary)

                Toggle("HD Video Call", isOn: $isVideo)
                    .tint(palette.gold)
                    .foregroundColor(palette.textPrimary)

                Button {
                    isSaving = true
                    VelCallHaptics.light()
                    Task {
                        let created = await store.scheduleNewCall(title: title, date: scheduledDate, isVideo: isVideo)
                        UIPasteboard.general.string = created.shareUrl
                        isSaving = false
                        store.showToast("Call scheduled · invite link copied")
                        dismiss()
                    }
                } label: {
                    HStack {
                        if isSaving { ProgressView().tint(palette.onGold) }
                        Text(isSaving ? "Scheduling…" : "Schedule & Copy Invite Link")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundColor(palette.onGold)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(Capsule().fill(palette.gold))
                }
                .buttonStyle(.plain)
                .disabled(isSaving)

                Spacer()
            }
            .padding()
            .background(palette.bg.ignoresSafeArea())
            .navigationTitle(store.tr("schedule_call"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(store.tr("cancel")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

public final class QRPreviewContainerUIView: UIView {
    public var previewLayer: AVCaptureVideoPreviewLayer?

    public override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer?.frame = bounds
    }
}

public struct QRCodeScannerRepresentable: UIViewRepresentable {
    public let onScanned: (String) -> Void

    public init(onScanned: @escaping (String) -> Void) {
        self.onScanned = onScanned
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(onScanned: onScanned)
    }

    public func makeUIView(context: Context) -> QRPreviewContainerUIView {
        let container = QRPreviewContainerUIView()
        container.backgroundColor = .black
        #if !targetEnvironment(simulator)
        let session = AVCaptureSession()
        if let device = AVCaptureDevice.default(for: .video),
           let input = try? AVCaptureDeviceInput(device: device),
           session.canAddInput(input) {
            session.addInput(input)
            let output = AVCaptureMetadataOutput()
            if session.canAddOutput(output) {
                session.addOutput(output)
                output.setMetadataObjectsDelegate(context.coordinator, queue: .main)
                if output.availableMetadataObjectTypes.contains(.qr) {
                    output.metadataObjectTypes = [.qr]
                }
            }
            let preview = AVCaptureVideoPreviewLayer(session: session)
            preview.videoGravity = .resizeAspectFill
            preview.frame = container.bounds
            container.layer.addSublayer(preview)
            container.previewLayer = preview
            context.coordinator.session = session
            DispatchQueue.global(qos: .userInitiated).async {
                session.startRunning()
            }
        }
        #endif
        return container
    }

    public func updateUIView(_ uiView: QRPreviewContainerUIView, context: Context) {
        uiView.previewLayer?.frame = uiView.bounds
    }

    public static func dismantleUIView(_ uiView: QRPreviewContainerUIView, coordinator: Coordinator) {
        let activeSession = coordinator.session
        coordinator.session = nil
        DispatchQueue.global(qos: .utility).async {
            activeSession?.stopRunning()
        }
    }

    public final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        let onScanned: (String) -> Void
        var session: AVCaptureSession?
        private var didEmit = false

        init(onScanned: @escaping (String) -> Void) {
            self.onScanned = onScanned
        }

        public func metadataOutput(
            _ output: AVCaptureMetadataOutput,
            didOutput metadataObjects: [AVMetadataObject],
            from connection: AVCaptureConnection
        ) {
            guard !didEmit,
                  let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
                  let value = readable.stringValue,
                  !value.isEmpty else { return }
            didEmit = true
            session?.stopRunning()
            onScanned(value)
        }
    }
}
