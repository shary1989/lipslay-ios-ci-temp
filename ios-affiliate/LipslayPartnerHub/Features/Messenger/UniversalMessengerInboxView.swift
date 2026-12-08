import SwiftUI
import PhotosUI
import LocalAuthentication
import UIKit

/// Tab 2: Universal Messenger Inbox — 1-row-per-peer deduplicated threads, 24h Stories strip, Groups & Broadcasts, Starred Messages, Call History, and PIN/Biometric Chat Vault.
struct UniversalMessengerInboxView: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @State private var showNewChatSheet: Bool = false
    @State private var showNewGroupSheet: Bool = false
    @State private var showNewBroadcastSheet: Bool = false
    @State private var showStatusComposerSheet: Bool = false
    @State private var activeStoryViewerUser: PartnerMessengerStatusUser?
    @State private var showStarredSheet: Bool = false
    @State private var showCallHistorySheet: Bool = false
    @State private var showVaultSheet: Bool = false
    @State private var pendingVaultMoveConversation: MessengerConversation?
    @State private var showPrivacySettingsSheet: Bool = false
    @State private var showContactsSettingsAlert: Bool = false

    var body: some View {
        NavigationStack(path: $viewModel.messengerPath) {
            Group {
                if !viewModel.isAuthenticated {
                    guestMessengerWelcomeView
                } else {
                    authenticatedInboxContent
                }
            }
            .background(PartnerHubTheme.pageBackground.ignoresSafeArea())
            .navigationTitle("Universal Chats")
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(for: MessengerConversation.self) { conversation in
                UniversalMessengerThreadView(conversation: conversation)
                    .environmentObject(viewModel)
            }
            .toolbar {
                if viewModel.isAuthenticated {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {
                            PartnerHaptics.lightImpact()
                            if AffiliateContactSyncService.isContactsPermissionDeniedOrRestricted() {
                                showContactsSettingsAlert = true
                            } else {
                                viewModel.openSmartContactsModal(initialTab: 0)
                            }
                        } label: {
                            Image(systemName: "person.2.circle")
                                .font(.subheadline.weight(.semibold))
                        }
                        .accessibilityLabel("Contacts & Privacy")

                        Menu {
                            Button {
                                showNewChatSheet = true
                            } label: {
                                Label("New Direct Chat", systemImage: "plus.bubble")
                            }
                            Button {
                                showNewGroupSheet = true
                            } label: {
                                Label("New Group Chat", systemImage: "person.3")
                            }
                            Button {
                                showNewBroadcastSheet = true
                            } label: {
                                Label("New Broadcast List", systemImage: "megaphone")
                            }
                            Divider()
                            Button {
                                showStatusComposerSheet = true
                            } label: {
                                Label("Post 24h Status", systemImage: "camera.aperture")
                            }
                            Button {
                                showStarredSheet = true
                            } label: {
                                Label("Starred Messages", systemImage: "star")
                            }
                            Button {
                                showCallHistorySheet = true
                            } label: {
                                Label("Call History", systemImage: "phone.arrow.down.left")
                            }
                            Button {
                                showVaultSheet = true
                            } label: {
                                Label("PIN-Locked Chat Vault (\(viewModel.vaultedConversations.count))", systemImage: "lock.shield")
                            }
                        } label: {
                            Image(systemName: "square.and.pencil")
                                .font(.subheadline.weight(.semibold))
                        }
                        .accessibilityLabel("New Chat")
                    }
                }
            }
            .sheet(isPresented: $showNewChatSheet) {
                NewDirectPartnerChatSheet()
                    .environmentObject(viewModel)
            }
            .sheet(isPresented: $showNewGroupSheet) {
                PartnerCreateGroupOrBroadcastSheet(isBroadcast: false)
                    .environmentObject(viewModel)
            }
            .sheet(isPresented: $showNewBroadcastSheet) {
                PartnerCreateGroupOrBroadcastSheet(isBroadcast: true)
                    .environmentObject(viewModel)
            }
            .sheet(isPresented: $showStatusComposerSheet) {
                PartnerStatusComposerSheet()
                    .environmentObject(viewModel)
            }
            .fullScreenCover(item: $activeStoryViewerUser) { storyUser in
                PartnerStoryViewerSheet(initialUser: storyUser)
                    .environmentObject(viewModel)
            }
            .sheet(isPresented: $showStarredSheet) {
                PartnerStarredMessagesSheet()
                    .environmentObject(viewModel)
            }
            .sheet(isPresented: $showCallHistorySheet) {
                PartnerCallHistorySheet()
                    .environmentObject(viewModel)
            }
            .sheet(isPresented: $showVaultSheet) {
                PartnerChatVaultSheet(pendingMoveConversation: $pendingVaultMoveConversation)
                    .environmentObject(viewModel)
            }
            .sheet(isPresented: $showPrivacySettingsSheet) {
                PartnerContactsPrivacySettingsSheet()
                    .environmentObject(viewModel)
            }
            .alert("Contacts Permission Needed", isPresented: $showContactsSettingsAlert) {
                Button("Open iOS Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                Button("Contacts & Privacy") {
                    showPrivacySettingsSheet = true
                }
                Button("Not Now", role: .cancel) {}
            } message: {
                Text("Contacts access is currently disabled in iOS Settings. Open iOS Settings to allow Contacts so you can find people you know and send referral invites.")
            }
        }
    }

    // MARK: - Authenticated Inbox

    private var authenticatedInboxContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                storiesStatusStrip

                quickConnectStrip

                messengerToolsPillRow

                filterPillsRow

                if viewModel.isLoadingConversations && viewModel.conversations.isEmpty {
                    ProgressView("Loading verified conversations…")
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else if viewModel.filteredConversations.isEmpty {
                    emptyConversationsCard
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(viewModel.filteredConversations) { conversation in
                            NavigationLink(value: conversation) {
                                ConversationRowCard(conversation: conversation)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button {
                                    PartnerHaptics.lightImpact()
                                    if viewModel.hasVaultPin {
                                        viewModel.moveConversationToVault(conversation)
                                    } else {
                                        pendingVaultMoveConversation = conversation
                                        showVaultSheet = true
                                    }
                                } label: {
                                    Label("Move to Chat Vault", systemImage: "lock.shield")
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .searchable(
            text: $viewModel.messengerSearchQuery,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Search experts, brands, or messages"
        )
        .refreshable {
            async let convs: Void = viewModel.loadConversations()
            async let stories: Void = viewModel.loadMessengerStatusFeed()
            _ = await (convs, stories)
        }
        .task {
            await viewModel.loadConversations()
            if viewModel.messengerStatusUsers.isEmpty {
                await viewModel.loadMessengerStatusFeed()
            }
            if !viewModel.hasEvaluatedMessengerContactsAutoPrompt {
                viewModel.hasEvaluatedMessengerContactsAutoPrompt = true
                if AffiliateContactSyncService.shouldAutoShowSoftDisclosure() {
                    try? await Task.sleep(nanoseconds: 1_800_000_000)
                    if !Task.isCancelled,
                       viewModel.isAuthenticated,
                       viewModel.selectedTab == .chats,
                       viewModel.messengerPath.isEmpty,
                       !viewModel.showSmartContactsSheet,
                       AffiliateContactSyncService.shouldAutoShowSoftDisclosure() {
                        viewModel.openSmartContactsModal(initialTab: 0)
                    }
                }
            }
        }
    }

    // MARK: - 24h Stories / Status Strip & Quick Tools

    private var storiesStatusStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                // My Status Composer / Viewer Ring
                let myStatusUser = viewModel.messengerStatusUsers.first(where: \.isMine)
                Button {
                    PartnerHaptics.lightImpact()
                    if let mine = myStatusUser, !mine.stories.isEmpty {
                        activeStoryViewerUser = mine
                    } else {
                        showStatusComposerSheet = true
                    }
                } label: {
                    VStack(spacing: 5) {
                        ZStack(alignment: .bottomTrailing) {
                            PartnerStatusRingAvatar(
                                name: viewModel.resolvedCreatorDisplayName,
                                avatarPath: viewModel.currentUser?.avatarUrl,
                                size: 54,
                                hasActiveStories: !(myStatusUser?.stories.isEmpty ?? true),
                                hasUnseen: myStatusUser?.hasUnseenStories ?? false
                            )

                            Button {
                                PartnerHaptics.lightImpact()
                                showStatusComposerSheet = true
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 10, weight: .black))
                                    .foregroundStyle(.white)
                                    .frame(width: 20, height: 20)
                                    .background(PartnerHubTheme.royalBlue)
                                    .clipShape(Circle())
                                    .overlay(Circle().stroke(PartnerHubTheme.canvas, lineWidth: 2))
                            }
                            .buttonStyle(.plain)
                        }

                        Text("My Status")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(PartnerHubTheme.textPrimary)
                            .lineLimit(1)
                    }
                    .frame(width: 64)
                }
                .buttonStyle(.plain)

                ForEach(viewModel.messengerStatusUsers.filter { !$0.isMine && !$0.stories.isEmpty }) { statusUser in
                    Button {
                        PartnerHaptics.lightImpact()
                        activeStoryViewerUser = statusUser
                    } label: {
                        VStack(spacing: 5) {
                            PartnerStatusRingAvatar(
                                name: statusUser.userName,
                                avatarPath: statusUser.userAvatar,
                                size: 54,
                                hasActiveStories: true,
                                hasUnseen: statusUser.hasUnseenStories
                            )

                            Text(statusUser.userName)
                                .font(.system(size: 11, weight: statusUser.hasUnseenStories ? .bold : .medium))
                                .foregroundStyle(PartnerHubTheme.textPrimary)
                                .lineLimit(1)
                        }
                        .frame(width: 64)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var messengerToolsPillRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                inboxToolChip(icon: "person.3.fill", title: "New Group", tint: PartnerHubTheme.royalBlue) {
                    showNewGroupSheet = true
                }
                inboxToolChip(icon: "megaphone.fill", title: "Broadcast", tint: PartnerHubTheme.velvetOrchid) {
                    showNewBroadcastSheet = true
                }
                inboxToolChip(icon: "star.fill", title: "Starred", tint: PartnerHubTheme.amber) {
                    showStarredSheet = true
                }
                inboxToolChip(icon: "phone.arrow.down.left", title: "Calls", tint: PartnerHubTheme.emerald) {
                    showCallHistorySheet = true
                }
                inboxToolChip(
                    icon: "lock.shield.fill",
                    title: "Vault (\(viewModel.vaultedConversations.count))",
                    tint: PartnerHubTheme.champagneGold
                ) {
                    showVaultSheet = true
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func inboxToolChip(icon: String, title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            PartnerHaptics.lightImpact()
            action()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PartnerHubTheme.textPrimary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(PartnerHubTheme.cardBackground)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(PartnerHubTheme.subtleBorder, lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
    }

    private var quickConnectStrip: some View {
        HStack(spacing: 10) {
            Button {
                showNewChatSheet = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "plus.bubble.fill")
                        .foregroundStyle(.white)
                    Text("New Direct Chat")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 8)
                .padding(.vertical, 11)
                .background(PartnerHubTheme.royalBlue)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

            Button {
                Task { await viewModel.openPartnerSupportChat() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "headphones.circle.fill")
                        .foregroundStyle(PartnerHubTheme.gold)
                    Text("Partner Support")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 8)
                .padding(.vertical, 11)
                .background(PartnerHubTheme.navy)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private var filterPillsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(PartnerHubViewModel.messengerFilters, id: \.self) { filter in
                    let isSelected = (viewModel.messengerFilter == filter)
                    let count = viewModel.filterPillCount(filter)
                    Button {
                        PartnerHaptics.lightImpact()
                        viewModel.messengerFilter = filter
                    } label: {
                        HStack(spacing: 5) {
                            Text(filter)
                                .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                            if count > 0 {
                                Text("\(count)")
                                    .font(.system(size: 11, weight: .bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(isSelected ? Color.white.opacity(0.24) : PartnerHubTheme.royalBlue.opacity(0.12))
                                    .clipShape(Capsule())
                            }
                        }
                        .foregroundStyle(isSelected ? .white : .primary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .background(isSelected ? PartnerHubTheme.royalBlue : PartnerHubTheme.cardBackground)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(isSelected ? Color.clear : PartnerHubTheme.subtleBorder, lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var emptyConversationsCard: some View {
        PartnerSectionCard {
            VStack(spacing: 12) {
                Image(systemName: "bubble.left.and.exclamationmark.bubble.right.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(PartnerHubTheme.royalBlue)

                Text("Start Your First Partner Chat")
                    .font(.headline)

                Text("Tap Chat on any Lipslay Specialist or External Brand card in Marketplace, or start a conversation by Mobile, Email, or Partner Code (LIPS-...).")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                HStack(spacing: 10) {
                    Button {
                        showNewChatSheet = true
                    } label: {
                        Text("+ New Chat")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(PartnerHubTheme.royalBlue)
                            .clipShape(Capsule())
                    }

                    Button {
                        viewModel.selectedTab = .marketplace
                    } label: {
                        Text("Browse Experts")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(PartnerHubTheme.royalBlue)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(PartnerHubTheme.royalBlue.opacity(0.12))
                            .clipShape(Capsule())
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
        }
    }

    // MARK: - Guest Welcome State

    private var guestMessengerWelcomeView: some View {
        ScrollView {
            VStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.bubble.fill")
                            .foregroundStyle(PartnerHubTheme.gold)
                        Text("LIPSLAY UNIVERSAL MESSENGER")
                            .font(.system(size: 11, weight: .bold))
                            .tracking(0.7)
                            .foregroundStyle(PartnerHubTheme.gold)
                    }

                    Text("Direct Chat & Photo Messaging with Specialists & Concierge")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)

                    Text("Coordinate custom promo codes, Reel collaborations, booking inquiries, and payout questions directly inside Lipslay Partner Hub—no app-switching required.")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.84))

                    Button {
                        viewModel.showAuthSheet = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "person.crop.circle.badge.checkmark")
                            Text("Sign In Free to Open Universal Chats")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(PartnerHubTheme.navyDeep)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(PartnerHubTheme.goldGradient)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                .padding(20)
                .background(PartnerHubTheme.heroGradient)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                PartnerSectionCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Included Free for Every Partner")
                            .font(.headline)

                        featureBullet(
                            icon: "person.2.fill",
                            title: "1:1 Direct Specialist & Brand Threads",
                            subtitle: "Tap Chat on any Marketplace offer card to message the Specialist or Brand Owner directly."
                        )
                        featureBullet(
                            icon: "photo.on.rectangle.angled",
                            title: "Photo & Offer Link Sharing",
                            subtitle: "Direct chat & photo messaging with Specialists, Brand Owners, and Concierge Support."
                        )
                        featureBullet(
                            icon: "qrcode.viewfinder",
                            title: "Connect via Partner Code (LIPS-...)",
                            subtitle: "Message fellow creators, creator teams, or account coordinators instantly."
                        )
                    }
                }
            }
            .padding(16)
        }
    }

    private func featureBullet(icon: String, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(PartnerHubTheme.royalBlue)
                .frame(width: 34, height: 34)
                .background(PartnerHubTheme.royalBlue.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Conversation Row Card

private struct ConversationRowCard: View {
    let conversation: MessengerConversation

    var body: some View {
        HStack(spacing: 12) {
            PartnerPeerAvatarView(
                name: conversation.peerName,
                avatarPath: conversation.peerAvatar,
                size: 50,
                isSupport: conversation.isSupport
            )

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(conversation.peerName)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    PartnerBadgePill(
                        title: conversation.isSupport ? "Support" : (conversation.isBroadcast ? "Broadcast" : (conversation.isGroup ? "Group" : conversation.peerRole)),
                        tint: conversation.isSupport ? PartnerHubTheme.emerald : (conversation.isBroadcast ? PartnerHubTheme.velvetOrchid : PartnerHubTheme.royalBlue)
                    )

                    Spacer(minLength: 4)

                    if !conversation.lastMessageAt.isEmpty {
                        Text(conversation.lastMessageAt.count > 16 ? String(conversation.lastMessageAt.suffix(8)) : conversation.lastMessageAt)
                            .font(.caption2)
                            .foregroundStyle(conversation.unreadCount > 0 ? PartnerHubTheme.royalBlue : .secondary)
                    }
                }

                HStack(spacing: 8) {
                    Text(conversation.lastMessagePreview)
                        .font(.footnote)
                        .foregroundStyle(conversation.unreadCount > 0 ? .primary : .secondary)
                        .fontWeight(conversation.unreadCount > 0 ? .semibold : .regular)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if conversation.unreadCount > 0 {
                        Text("\(conversation.unreadCount)")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(PartnerHubTheme.royalBlue)
                            .clipShape(Capsule())
                    }
                }
            }
        }
        .padding(13)
        .background(PartnerHubTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(PartnerHubTheme.subtleBorder, lineWidth: 0.75)
        )
    }
}

// MARK: - Reusable Peer Avatar View

struct PartnerPeerAvatarView: View {
    let name: String
    let avatarPath: String?
    var size: CGFloat = 44
    var isSupport: Bool = false

    private var resolvedURL: URL? {
        guard let normalized = PartnerURLNormalizer.normalizeAssetURL(avatarPath) else {
            return nil
        }
        return URL(string: normalized)
    }

    private var initials: String {
        let parts = name
            .split(separator: " ")
            .prefix(2)
            .compactMap { $0.first.map(String.init) }
        let joined = parts.joined().uppercased()
        return joined.isEmpty ? "LP" : joined
    }

    var body: some View {
        ZStack {
            if let url = resolvedURL {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    default:
                        fallbackCircle
                    }
                }
            } else {
                fallbackCircle
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    private var fallbackCircle: some View {
        Circle()
            .fill(isSupport ? PartnerHubTheme.heroGradient : LinearGradient(colors: [PartnerHubTheme.royalBlue, PartnerHubTheme.navy], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(
                Text(initials)
                    .font(.system(size: size * 0.36, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            )
    }
}

// MARK: - `+ New Chat` Sheet (Start Chat by Phone, Email, or `LIPS-...` Partner Code)

private struct NewDirectPartnerChatSheet: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.dismiss) private var dismiss

    enum LookupType: String, CaseIterable {
        case phone = "Mobile"
        case email = "Email"
        case partnerCode = "Partner Code"
    }

    @State private var lookupType: LookupType = .phone
    @State private var dialCode: String = "+971"
    @State private var identifierInput: String = ""
    @State private var greetingText: String = ""

    private let dialCodes: [String] = ["+971", "+966", "+974", "+973", "+968", "+44", "+1", "+92", "+91"]

    private var effectiveIdentifier: String {
        let clean = identifierInput.trimmingCharacters(in: .whitespacesAndNewlines)
        switch lookupType {
        case .phone:
            let digits = clean.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
            guard !digits.isEmpty else { return "" }
            if digits.hasPrefix("+") { return digits }
            let trimmedZero = digits.hasPrefix("0") ? String(digits.dropFirst()) : digits
            return "\(dialCode)\(trimmedZero)"
        case .email:
            return clean
        case .partnerCode:
            return clean.uppercased()
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Find Specialist, Brand Owner, or Partner") {
                    Picker("Lookup By", selection: $lookupType) {
                        ForEach(LookupType.allCases, id: \.self) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)

                    switch lookupType {
                    case .phone:
                        HStack {
                            Picker("Code", selection: $dialCode) {
                                ForEach(dialCodes, id: \.self) { code in
                                    Text(code).tag(code)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 84)

                            TextField("5X XXX XXXX", text: $identifierInput)
                                .keyboardType(.phonePad)
                        }
                    case .email:
                        TextField("partner@brand.com", text: $identifierInput)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    case .partnerCode:
                        TextField("LIPS-XXXX", text: $identifierInput)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                    }
                }

                Section("Initial Message (Optional)") {
                    TextField("Hi! I'd love to collaborate on promoting your offer…", text: $greetingText, axis: .vertical)
                        .lineLimit(2...4)
                }

                Section {
                    Button {
                        Task {
                            let ok = await viewModel.startNewDirectChat(
                                identifier: effectiveIdentifier,
                                initialMessage: greetingText.isEmpty ? nil : greetingText
                            )
                            if ok { dismiss() }
                        }
                    } label: {
                        HStack {
                            Spacer()
                            if viewModel.isOpeningDirectChat {
                                ProgressView()
                            } else {
                                Label("Open Direct 1:1 Chat", systemImage: "paperplane.fill")
                                    .fontWeight(.semibold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(effectiveIdentifier.isEmpty || viewModel.isOpeningDirectChat)

                    Button {
                        Task {
                            await viewModel.openPartnerSupportChat()
                            dismiss()
                        }
                    } label: {
                        HStack {
                            Spacer()
                            Label("Message Official Partner Support", systemImage: "headphones")
                                .foregroundStyle(PartnerHubTheme.emerald)
                            Spacer()
                        }
                    }
                }
            }
            .navigationTitle("Start New Chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - 24h Story Ring Avatar

struct PartnerStatusRingAvatar: View {
    let name: String
    let avatarPath: String?
    var size: CGFloat = 54
    var hasActiveStories: Bool
    var hasUnseen: Bool

    var body: some View {
        ZStack {
            if hasActiveStories {
                Circle()
                    .strokeBorder(
                        hasUnseen
                            ? AnyShapeStyle(PartnerHubTheme.storyRingAngularGradient)
                            : AnyShapeStyle(PartnerHubTheme.textSecondary.opacity(0.45)),
                        lineWidth: 2.5
                    )
                    .frame(width: size + 7, height: size + 7)
            } else {
                Circle()
                    .strokeBorder(PartnerHubTheme.subtleBorder, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .frame(width: size + 7, height: size + 7)
            }

            PartnerPeerAvatarView(
                name: name,
                avatarPath: avatarPath,
                size: size,
                isSupport: false
            )
        }
    }
}

// MARK: - 24h Status Composer Sheet (`POST /api/stories` / `/api/messenger/status`)

struct PartnerStatusComposerSheet: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.dismiss) private var dismiss

    enum StatusMode: String, CaseIterable {
        case text = "Text"
        case photo = "Photo"
    }

    @State private var mode: StatusMode = .text
    @State private var statusText: String = ""
    @State private var selectedHex: String = "#161122"
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var photoJpegData: Data?
    @State private var previewImage: UIImage?
    @State private var errorMessage: String?

    private let colorPresets: [(hex: String, color: Color)] = [
        ("#161122", PartnerHubTheme.obsidian),
        ("#E11D48", PartnerHubTheme.roseCoralSolid),
        ("#9333EA", PartnerHubTheme.velvetOrchid),
        ("#059669", PartnerHubTheme.emerald),
        ("#D97706", PartnerHubTheme.amber)
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("Status Type") {
                    Picker("Type", selection: $mode) {
                        ForEach(StatusMode.allCases, id: \.self) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if mode == .text {
                    Section("24h Text Status") {
                        TextField("Share a promo update, live schedule, or tip…", text: $statusText, axis: .vertical)
                            .lineLimit(3...6)

                        HStack(spacing: 12) {
                            Text("Backdrop")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            ForEach(colorPresets, id: \.hex) { preset in
                                Button {
                                    selectedHex = preset.hex
                                } label: {
                                    Circle()
                                        .fill(preset.color)
                                        .frame(width: 28, height: 28)
                                        .overlay(
                                            Circle()
                                                .strokeBorder(.white, lineWidth: selectedHex == preset.hex ? 2.5 : 0)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                } else {
                    Section("24h Photo Status") {
                        PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                            HStack(spacing: 12) {
                                if let previewImage {
                                    Image(uiImage: previewImage)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 60, height: 60)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                } else {
                                    Image(systemName: "photo.badge.plus")
                                        .font(.title2)
                                        .foregroundStyle(PartnerHubTheme.royalBlue)
                                        .frame(width: 60, height: 60)
                                        .background(PartnerHubTheme.royalBlue.opacity(0.12))
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                Text(previewImage == nil ? "Choose Photo from Library" : "Change Photo")
                                    .font(.subheadline.weight(.semibold))
                            }
                        }

                        TextField("Optional caption…", text: $statusText, axis: .vertical)
                            .lineLimit(2...4)
                    }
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
                        Task { await publishStatus() }
                    } label: {
                        HStack {
                            Spacer()
                            if viewModel.isPublishingStatus {
                                ProgressView()
                            } else {
                                Label("Share 24h Status", systemImage: "paperplane.fill")
                                    .fontWeight(.bold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(isSubmitDisabled || viewModel.isPublishingStatus)
                }
            }
            .navigationTitle("Post 24h Status")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let raw = try? await newItem.loadTransferable(type: Data.self),
                       let img = UIImage(data: raw),
                       let jpeg = img.jpegData(compressionQuality: 0.82) {
                        photoJpegData = jpeg
                        previewImage = img
                        errorMessage = nil
                    } else {
                        errorMessage = "Could not load selected photo."
                    }
                }
            }
        }
    }

    private var isSubmitDisabled: Bool {
        if mode == .text {
            return statusText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return photoJpegData == nil
    }

    @MainActor
    private func publishStatus() async {
        errorMessage = nil
        do {
            if mode == .text {
                try await viewModel.publishTextStatus(text: statusText, backgroundHex: selectedHex)
            } else if let jpeg = photoJpegData {
                try await viewModel.publishPhotoStatus(jpegData: jpeg, caption: statusText)
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Full-Screen Dark Story Viewer (`POST /api/stories/{id}/seen`)

struct PartnerStoryViewerSheet: View {
    let initialUser: PartnerMessengerStatusUser

    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var currentIndex: Int = 0
    @State private var replyText: String = ""

    private var activeUser: PartnerMessengerStatusUser {
        viewModel.messengerStatusUsers.first(where: { $0.id == initialUser.id }) ?? initialUser
    }

    private var stories: [PartnerMessengerStatusItem] {
        activeUser.stories
    }

    private var currentStory: PartnerMessengerStatusItem? {
        guard !stories.isEmpty else { return nil }
        let safeIdx = min(max(0, currentIndex), stories.count - 1)
        return stories[safeIdx]
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let story = currentStory {
                storyContentView(story)

                HStack(spacing: 0) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if currentIndex > 0 {
                                currentIndex -= 1
                            }
                        }
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if currentIndex + 1 < stories.count {
                                currentIndex += 1
                            } else {
                                dismiss()
                            }
                        }
                }
                .padding(.vertical, 80)

                VStack(spacing: 10) {
                    // Segmented Progress Bars
                    HStack(spacing: 4) {
                        ForEach(0..<stories.count, id: \.self) { idx in
                            Capsule()
                                .fill(idx <= currentIndex ? Color.white : Color.white.opacity(0.32))
                                .frame(height: 3)
                        }
                    }

                    // Header
                    HStack(spacing: 10) {
                        PartnerPeerAvatarView(
                            name: activeUser.userName,
                            avatarPath: activeUser.userAvatar,
                            size: 36,
                            isSupport: false
                        )
                        VStack(alignment: .leading, spacing: 1) {
                            Text(activeUser.isMine ? "My Status" : activeUser.userName)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                            Text(story.createdAt)
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.75))
                        }
                        Spacer()
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                                .background(Color.white.opacity(0.18))
                                .clipShape(Circle())
                        }
                    }

                    Spacer()

                    if !activeUser.isMine && activeUser.userId > 0 {
                        HStack(spacing: 8) {
                            TextField("Reply to \(activeUser.userName)'s status…", text: $replyText)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(Color.white.opacity(0.16))
                                .foregroundStyle(.white)
                                .clipShape(Capsule())

                            Button {
                                let clean = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !clean.isEmpty else { return }
                                replyText = ""
                                Task {
                                    let opened = await viewModel.startNewDirectChat(
                                        identifier: "\(activeUser.userId)",
                                        initialMessage: "[Status Reply]: \(story.text.isEmpty ? "24h Status" : story.text)\n\(clean)"
                                    )
                                    if opened {
                                        dismiss()
                                    }
                                }
                            } label: {
                                Image(systemName: "arrow.up.circle.fill")
                                    .font(.system(size: 32))
                                    .foregroundStyle(PartnerHubTheme.champagneLight)
                            }
                            .disabled(replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
            } else {
                ProgressView()
                    .tint(.white)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if let firstUnseenIdx = stories.firstIndex(where: { !$0.isSeen }) {
                currentIndex = firstUnseenIdx
            }
            if let s = currentStory {
                viewModel.markStorySeen(s)
            }
        }
        .onChange(of: currentIndex) { _, _ in
            if let s = currentStory {
                viewModel.markStorySeen(s)
            }
        }
    }

    @ViewBuilder
    private func storyContentView(_ story: PartnerMessengerStatusItem) -> some View {
        if let mediaStr = story.mediaUrl, let url = URL(string: mediaStr) {
            ZStack(alignment: .bottom) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    default:
                        ProgressView()
                            .tint(.white)
                    }
                }
                if !story.text.isEmpty {
                    Text(story.text)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.60))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .padding(.bottom, 76)
                        .padding(.horizontal, 20)
                }
            }
        } else {
            ZStack {
                PartnerStoryHexColor.color(from: story.backgroundHex)
                    .ignoresSafeArea()
                Text(story.text.isEmpty ? "24h Status" : story.text)
                    .font(PartnerHubTheme.editorialFont(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(28)
            }
        }
    }
}

private enum PartnerStoryHexColor {
    static func color(from hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        guard Scanner(string: cleaned).scanHexInt64(&int), cleaned.count == 6 else {
            return PartnerHubTheme.obsidian
        }
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}

// MARK: - New Group & New Broadcast Creation Sheet

struct PartnerCreateGroupOrBroadcastSheet: View {
    let isBroadcast: Bool

    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var titleInput: String = ""
    @State private var initialMessage: String = ""
    @State private var selectedUserIds: Set<Int> = []
    @State private var errorMessage: String?

    private var candidatePeers: [(id: Int, name: String, subtitle: String, avatar: String?)] {
        var seen = Set<Int>()
        var results: [(Int, String, String, String?)] = []
        for conv in viewModel.conversations {
            if let pid = conv.peerUserId, pid > 0, !seen.contains(pid) {
                seen.insert(pid)
                results.append((pid, conv.peerName, conv.peerRole, conv.peerAvatar))
            }
        }
        for match in viewModel.smartContactsState.onLipslayContacts {
            let uid = match.matchedUserId
            if uid > 0, !seen.contains(uid) {
                seen.insert(uid)
                results.append((uid, match.name, match.matchedRole.isEmpty ? "Partner" : match.matchedRole, nil))
            }
        }
        return results
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(isBroadcast ? "Broadcast List Details" : "Group Details") {
                    TextField(isBroadcast ? "Broadcast Name (e.g. VIP Salon Clients)" : "Group Name (e.g. Dubai Creators)", text: $titleInput)
                    if !isBroadcast {
                        TextField("Welcome message (optional)", text: $initialMessage, axis: .vertical)
                            .lineLimit(2...3)
                    }
                }

                Section("Select Members (\(selectedUserIds.count) selected)") {
                    if candidatePeers.isEmpty {
                        Text("No peer contacts available yet. Start a direct chat or sync Contacts first.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(candidatePeers, id: \.id) { peer in
                            let isSelected = selectedUserIds.contains(peer.id)
                            Button {
                                if isSelected {
                                    selectedUserIds.remove(peer.id)
                                } else {
                                    selectedUserIds.insert(peer.id)
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    PartnerPeerAvatarView(name: peer.name, avatarPath: peer.avatar, size: 34)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(peer.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        Text(peer.subtitle)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(isSelected ? PartnerHubTheme.royalBlue : .secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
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
                        Task { await createNow() }
                    } label: {
                        HStack {
                            Spacer()
                            if viewModel.isCreatingGroupOrBroadcast {
                                ProgressView()
                            } else {
                                Label(
                                    isBroadcast ? "Create Broadcast List" : "Create Group Chat",
                                    systemImage: isBroadcast ? "megaphone.fill" : "person.3.fill"
                                )
                                .fontWeight(.bold)
                            }
                            Spacer()
                        }
                    }
                    .disabled(titleInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isCreatingGroupOrBroadcast)
                }
            }
            .navigationTitle(isBroadcast ? "New Broadcast" : "New Group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    @MainActor
    private func createNow() async {
        errorMessage = nil
        do {
            try await viewModel.createGroupOrBroadcast(
                name: titleInput,
                participantIds: Array(selectedUserIds),
                isBroadcast: isBroadcast,
                initialMessage: initialMessage.isEmpty ? nil : initialMessage
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Starred Messages Sheet (`GET /api/messenger/starred`)

struct PartnerStarredMessagesSheet: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.isLoadingStarredMessages && viewModel.starredMessages.isEmpty {
                    ProgressView("Loading starred messages…")
                } else if viewModel.starredMessages.isEmpty {
                    ContentUnavailableView(
                        "No Starred Messages",
                        systemImage: "star.slash",
                        description: Text("Long-press any message in a chat and choose Star to save important details here.")
                    )
                } else {
                    List {
                        ForEach(viewModel.starredMessages) { msg in
                            Button {
                                dismiss()
                                if !msg.conversationId.isEmpty {
                                    viewModel.openConversationById(msg.conversationId)
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(msg.senderName.isEmpty ? "Partner Message" : msg.senderName)
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(PartnerHubTheme.royalBlue)
                                        Spacer()
                                        Text(msg.createdAt)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(msg.body.isEmpty ? "Attachment" : msg.body)
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                        .lineLimit(3)
                                }
                                .padding(.vertical, 3)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    Task {
                                        await viewModel.toggleStarMessage(msg, in: msg.conversationId)
                                    }
                                } label: {
                                    Label("Unstar", systemImage: "star.slash")
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Starred Messages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                await viewModel.loadStarredMessages()
            }
            .refreshable {
                await viewModel.loadStarredMessages()
            }
        }
    }
}

// MARK: - Call History Sheet (`GET /api/messenger/call-history` with 1-Tap Voice/Video Callback)

struct PartnerCallHistorySheet: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.isLoadingCallHistory && viewModel.callHistory.isEmpty {
                    ProgressView("Loading call logs…")
                } else if viewModel.callHistory.isEmpty {
                    ContentUnavailableView(
                        "No Call History Yet",
                        systemImage: "phone.badge.waveform",
                        description: Text("Voice and HD Video calls with Lipslay Specialists and Partners appear here.")
                    )
                } else {
                    List {
                        ForEach(viewModel.callHistory) { log in
                            HStack(spacing: 12) {
                                PartnerPeerAvatarView(
                                    name: log.peerName,
                                    avatarPath: log.peerAvatar,
                                    size: 42
                                )

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(log.peerName)
                                        .font(.subheadline.weight(.bold))
                                    HStack(spacing: 5) {
                                        Image(systemName: log.status == "missed" ? "phone.arrow.down.left.fill" : (log.direction == "incoming" ? "phone.arrow.down.left" : "phone.arrow.up.right"))
                                            .font(.caption2)
                                            .foregroundStyle(log.status == "missed" ? PartnerHubTheme.crimson : PartnerHubTheme.emerald)
                                        Text("\(log.isVideo ? "Video" : "Voice") • \(log.formattedDuration) • \(log.createdAt)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }

                                Spacer()

                                Button {
                                    callBack(log: log, video: false)
                                } label: {
                                    Image(systemName: "phone.fill")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(PartnerHubTheme.emerald)
                                        .frame(width: 34, height: 34)
                                        .background(PartnerHubTheme.emerald.opacity(0.14))
                                        .clipShape(Circle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    callBack(log: log, video: true)
                                } label: {
                                    Image(systemName: "video.fill")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(PartnerHubTheme.royalBlue)
                                        .frame(width: 34, height: 34)
                                        .background(PartnerHubTheme.royalBlue.opacity(0.14))
                                        .clipShape(Circle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Call History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                await viewModel.loadCallHistory()
            }
            .refreshable {
                await viewModel.loadCallHistory()
            }
        }
    }

    private func callBack(log: PartnerCallLogItem, video: Bool) {
        let conv = viewModel.conversations.first(where: {
            (!log.conversationId.isEmpty && $0.id == log.conversationId)
                || (log.peerUserId != nil && $0.peerUserId == log.peerUserId)
        }) ?? MessengerConversation(
            id: log.conversationId.isEmpty ? (log.conversationUuid.isEmpty ? log.id : log.conversationUuid) : log.conversationId,
            numericId: Int(log.conversationId),
            uuid: log.conversationUuid,
            peerUserId: log.peerUserId,
            peerName: log.peerName,
            peerAvatar: log.peerAvatar
        )
        dismiss()
        Task {
            _ = await PartnerVoipCallManager.shared.startOutgoingCall(conversation: conv, video: video)
        }
    }
}

// MARK: - PIN-Locked Chat Vault Sheet (4-Digit PIN + Biometrics)

struct PartnerChatVaultSheet: View {
    @Binding var pendingMoveConversation: MessengerConversation?

    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var pinInput: String = ""
    @State private var confirmPinInput: String = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if !viewModel.hasVaultPin {
                    pinSetupView
                } else if !viewModel.isVaultUnlocked {
                    pinUnlockView
                } else {
                    unlockedVaultListView
                }
            }
            .navigationTitle("Chat Vault")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        pendingMoveConversation = nil
                        dismiss()
                    }
                }
                if viewModel.isVaultUnlocked {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Lock") {
                            viewModel.lockVault()
                            pinInput = ""
                        }
                    }
                }
            }
            .onDisappear {
                pendingMoveConversation = nil
            }
        }
    }

    private var pinSetupView: some View {
        Form {
            Section("Create 4-Digit Vault PIN") {
                SecureField("Enter 4-digit PIN", text: $pinInput)
                    .keyboardType(.numberPad)
                SecureField("Confirm 4-digit PIN", text: $confirmPinInput)
                    .keyboardType(.numberPad)
            }
            if let errorMessage, !errorMessage.isEmpty {
                Section {
                    Text(errorMessage)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(PartnerHubTheme.crimson)
                }
            }
            Section {
                Button("Set Vault PIN & Unlock") {
                    let clean1 = pinInput.filter(\.isNumber)
                    let clean2 = confirmPinInput.filter(\.isNumber)
                    guard clean1.count == 4 else {
                        errorMessage = "PIN must be exactly 4 digits."
                        return
                    }
                    guard clean1 == clean2 else {
                        errorMessage = "PIN entries do not match."
                        return
                    }
                    if viewModel.setupVaultPin(clean1) {
                        errorMessage = nil
                        if let pending = pendingMoveConversation {
                            viewModel.moveConversationToVault(pending)
                            pendingMoveConversation = nil
                        }
                    }
                }
                .fontWeight(.bold)
            }
        }
    }

    private var pinUnlockView: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 48))
                .foregroundStyle(PartnerHubTheme.champagneGold)

            Text("PIN-Locked Chat Vault")
                .font(.title3.weight(.bold))

            Text("Enter your 4-digit PIN or use Face ID / Touch ID to view hidden conversations.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            SecureField("4-digit PIN", text: $pinInput)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .font(.title2.weight(.bold).monospacedDigit())
                .padding()
                .frame(width: 180)
                .background(PartnerHubTheme.subtleSurface)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .onChange(of: pinInput) { _, newVal in
                    let digits = String(newVal.filter(\.isNumber).prefix(4))
                    if digits != newVal { pinInput = digits }
                    if digits.count == 4 {
                        if viewModel.verifyVaultPin(digits) {
                            errorMessage = nil
                        } else {
                            errorMessage = "Incorrect PIN. Try again."
                            pinInput = ""
                        }
                    }
                }

            if let errorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PartnerHubTheme.crimson)
            }

            Button {
                authenticateWithBiometrics()
            } label: {
                Label("Unlock with Face ID / Touch ID", systemImage: "faceid")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(PartnerHubTheme.royalBlue)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)

            Spacer()
        }
        .onAppear {
            authenticateWithBiometrics()
        }
    }

    private var unlockedVaultListView: some View {
        Group {
            if viewModel.vaultedConversations.isEmpty {
                ContentUnavailableView(
                    "Vault Is Empty",
                    systemImage: "lock.open",
                    description: Text("Long-press any conversation in Universal Chats and select Move to Chat Vault.")
                )
            } else {
                List {
                    ForEach(viewModel.vaultedConversations) { conv in
                        Button {
                            dismiss()
                            viewModel.messengerPath = [conv]
                        } label: {
                            ConversationRowCard(conversation: conv)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                viewModel.removeConversationFromVault(conv)
                            } label: {
                                Label("Remove from Vault", systemImage: "lock.open")
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Unhide") {
                                viewModel.removeConversationFromVault(conv)
                            }
                            .tint(PartnerHubTheme.emerald)
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    private func authenticateWithBiometrics() {
        let context = LAContext()
        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &authError)
                || context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            return
        }
        let policy: LAPolicy = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
            ? .deviceOwnerAuthenticationWithBiometrics
            : .deviceOwnerAuthentication
        context.evaluatePolicy(policy, localizedReason: "Unlock your PIN-protected Chat Vault") { success, _ in
            Task { @MainActor in
                if success {
                    viewModel.markVaultUnlockedByBiometrics()
                }
            }
        }
    }
}
