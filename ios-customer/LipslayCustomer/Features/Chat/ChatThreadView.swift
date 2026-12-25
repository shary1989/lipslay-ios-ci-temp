import SwiftUI
import Combine
import PhotosUI
import UIKit
import UniformTypeIdentifiers
import AVFoundation
import AVKit
import MapKit
import CoreLocation

struct ChatReplyTarget: Equatable {
    let id: Int
    let uuid: String
    let senderName: String
    let preview: String
}

/// Messenger thread (1:1 parity with Android `:core-chat` LOCK-136..LOCK-160:
/// Locked canonical peer name in header, Contact Profile Sheet (`GET /v1/chat/social-profile/{id}`),
/// Top Pinned Message Banner (`POST /messenger/conversations/{uuid}/messages/{id}/pin`),
/// Document Attachment Card (`.pdf`, `.doc`, `.docx`, `.xls`, `.xlsx`, `.csv`, `.txt`, `.zip`),
/// In-App Forward Picker Sheet, Hands-Free Voice Recording Lock + Pause/Resume + 16-bar live waveform,
/// Floating Scroll-to-Bottom with unread counter, `edited • ` + `FAILED` state, and `Delete for Everyone`).
struct ChatThreadView: View {
    let conversation: LipslayJSON
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var realtime = RealtimeChatClient.shared
    @State private var messages: [LipslayJSON] = []
    @State private var text = ""
    @State private var replyTarget: ChatReplyTarget?
    @State private var peerIsTyping = false
    @State private var peerIsRecording = false
    @State private var isLoading = false
    @State private var isSendingPhoto = false
    @State private var attachmentErrorBanner: String?
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showDocumentImporter = false
    @State private var showLocationShareSheet = false
    @State private var showGroupAdminSheet = false
    @State private var showStarredSheet = false
    @State private var lockedPeerName: String = ""
    @State private var showSafetyBanner = false
    @State private var showContactProfileSheet = false
    @State private var showSocialSlideSheet = false
    @State private var pinnedMessageId: String = ""
    @State private var pinnedMessagePreview: String = ""
    @State private var editingMessageId: String? = nil
    @State private var forwardingMessageText: String? = nil
    @State private var lightboxItem: CustomerLightboxItem? = nil
    @State private var pendingLightboxItem: CustomerLightboxItem? = nil
    @State private var activeViewOnceTarget: CustomerViewOnceTarget? = nil
    @State private var openedViewOnceIds: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "opened_view_once_msg_ids") ?? [])
    @State private var deletedForMeIds: Set<String> = []
    @State private var starRefreshTick = 0
    @State private var showCameraStudio = false
    @State private var isViewOnceEnabled = false
    @State private var showClearOrDeleteDialog = false
    @State private var showScrollToBottomButton = false
    @State private var unreadBelowCount = 0
    @State private var showCreatePollSheet = false
    @State private var showScheduleMessageSheet = false
    @State private var showScheduledOutboxSheet = false
    @State private var scheduledMessages: [ScheduledChatMessageItem] = []
    @State private var showMediaDocsLinksSheet = false
    @State private var showE2EESafetySheet = false
    private struct DirectDmSheetItem: Identifiable {
        let id: String
        let conversation: LipslayJSON
    }

    @State private var disappearingTimer: String = ""
    @State private var initialUnreadDividerMessageId: String = ""
    @State private var initialUnreadCountSnapshot: Int = 0
    @State private var hideMemberContacts: Bool = false
    @State private var isOpeningDirectChat = false
    @State private var activeDirectDmItem: DirectDmSheetItem? = nil
    @State private var activePeerName: String = ""
    @State private var isSharingLiveLocation = false
    @State private var liveLocationExpiresAt: Date? = nil
    @State private var liveLocationTask: Task<Void, Never>? = nil

    // LOCK-151 Hands-Free + 1-Touch Hold/Slide Voice Recording
    @StateObject private var voiceRecorder = ChatVoiceRecorderController()
    @State private var isRecordingVoice = false
    @State private var isVoiceLocked = false
    @State private var isVoicePaused = false
    @State private var micDragOffset: CGSize = .zero
    @State private var isPressingMicGesture = false
    @State private var isViewActive = true

    private let api = AppEnvironment.shared.api
    private let session = SessionStore.shared

    private var convId: Int {
        conversation.int("id") != 0 ? conversation.int("id") : conversation.int("conversation_id")
    }

    private var uuid: String {
        let u = conversation.string("uuid")
        return u.isEmpty ? (convId > 0 ? "\(convId)" : conversation.string("id")) : u
    }

    private var draftStorageKey: String {
        "draft_\(uuid)"
    }

    private var pinStorageKey: String {
        "pinned_msg_\(uuid)"
    }

    private var safetyBannerKey: String {
        let key = !uuid.isEmpty ? uuid : "\(convId)"
        return "safety_banner_dismissed_customer_\(key)"
    }

    private var deletedForMeStorageKey: String {
        "deleted_for_me_customer_\(uuid)"
    }

    private var isGroupConversation: Bool {
        conversation.bool("is_group") || conversation.string("type").lowercased() == "group"
    }

    private var isBroadcastConversation: Bool {
        conversation.bool("is_broadcast") || conversation.string("type").lowercased() == "broadcast"
    }

    private var peerUserId: Int {
        let peer = conversation.json("peer")
        if peer.int("id") > 0 { return peer.int("id") }
        if conversation.int("peer_id") > 0 { return conversation.int("peer_id") }
        let provider = conversation.json("provider")
        if provider.int("id") > 0 { return provider.int("id") }
        return convId
    }

    /// LOCK-142 + LOCK-159 Parity: Canonical peer display name preferring `peer.name` / `provider.staff.name` and sanitizing `"google"`.
    private var peerDisplayName: String {
        if !lockedPeerName.isEmpty { return lockedPeerName }
        let peer = conversation.json("peer")
        let provider = conversation.json("provider")
        let providerStaff = provider.json("staff")
        let candidates = [
            peer.string("name"),
            providerStaff.string("name"),
            conversation.string("peer_name"),
            conversation.string("name"),
            conversation.string("title"),
            provider.string("name")
        ]
        for c in candidates {
            let trimmed = c.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.lowercased() == "google" { return "Lipslay Receptionist" }
            if !trimmed.isEmpty { return trimmed }
        }
        let bid = conversation.int("booking_id", default: conversation.int("order_id"))
        return bid > 0 ? "Service Expert" : "Lipslay User"
    }

    private var peerAvatar: String {
        let peer = conversation.json("peer")
        let provider = conversation.json("provider")
        let providerStaff = provider.json("staff")
        if !peer.string("avatar").isEmpty { return peer.string("avatar") }
        if !conversation.string("avatar").isEmpty { return conversation.string("avatar") }
        if !providerStaff.string("avatar").isEmpty { return providerStaff.string("avatar") }
        return provider.string("avatar")
    }

    var body: some View {
        VStack(spacing: 0) {
            // Canonical Thread Header (LOCK-142 + LOCK-151 Profile Sheet & 3-Dot Menu)
            HStack(spacing: 10) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(LipslayPalette.ink)
                        .frame(width: 34, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    showContactProfileSheet = true
                } label: {
                    HStack(spacing: 10) {
                        LipslayAsyncImage(path: peerAvatar)
                            .frame(width: 38, height: 38)
                            .clipShape(Circle())

                        VStack(alignment: .leading, spacing: 1) {
                            Text(peerDisplayName)
                                .font(.titleMedium)
                                .foregroundColor(LipslayPalette.ink)
                                .lineLimit(1)
                            let isPeerOnline = realtime.isUserOnline(peerUserId)
                            let baseSub = isGroupConversation
                                ? "Group Chat • Tap for admin & members"
                                : (isBroadcastConversation
                                    ? "Broadcast Campaign"
                                    : (isPeerOnline ? "● Online" : "Verified Lipslay Chat • Tap for info"))
                            let subtitleText = peerIsRecording
                                ? "🎤 recording audio…"
                                : (peerIsTyping
                                    ? "typing…"
                                    : (disappearingTimer.isEmpty ? baseSub : "⏱ \(disappearingTimerLabel) • \(baseSub)"))
                            Text(subtitleText)
                                .font(.system(size: 11, weight: (peerIsTyping || peerIsRecording || isPeerOnline) ? .semibold : .regular))
                                .foregroundColor((peerIsTyping || peerIsRecording || isPeerOnline) ? Color(hex: 0x10B981) : LipslayPalette.mute)
                        }
                    }
                }
                .buttonStyle(.plain)

                Spacer()
                Button(action: startCall) {
                    Image(systemName: "phone.fill")
                        .foregroundColor(LipslayPalette.navBlue)
                        .frame(width: 36, height: 36)
                        .background(LipslayPalette.surface2)
                        .clipShape(Circle())
                }
                Button(action: startVideoCall) {
                    Image(systemName: "video.fill")
                        .foregroundColor(LipslayPalette.navBlue)
                        .frame(width: 36, height: 36)
                        .background(LipslayPalette.surface2)
                        .clipShape(Circle())
                }
                Menu {
                    if isGroupConversation {
                        Button {
                            showGroupAdminSheet = true
                        } label: {
                            Label("Group Admin & Members", systemImage: "person.3.sequence.fill")
                        }
                    }
                    Button {
                        showContactProfileSheet = true
                    } label: {
                        Label("View Contact Profile", systemImage: "person.crop.circle")
                    }
                    Button {
                        showSocialSlideSheet = true
                    } label: {
                        Label("Social Profile & Report", systemImage: "shield.lefthalf.filled")
                    }
                    Button {
                        showMediaDocsLinksSheet = true
                    } label: {
                        Label("Media, Links & Docs", systemImage: "photo.on.rectangle.angled")
                    }
                    Button {
                        showE2EESafetySheet = true
                    } label: {
                        Label("Verify Encryption (E2EE)", systemImage: "lock.shield")
                    }
                    Menu {
                        Button("Off") { updateDisappearingTimer("") }
                        Button("24 Hours") { updateDisappearingTimer("24h") }
                        Button("7 Days") { updateDisappearingTimer("7d") }
                        Button("90 Days") { updateDisappearingTimer("90d") }
                    } label: {
                        Label("Disappearing Messages", systemImage: "timer")
                    }
                    Button {
                        showStarredSheet = true
                    } label: {
                        Label("⭐ Starred Messages", systemImage: "star.fill")
                    }
                    Button {
                        toggleConversationArchive()
                    } label: {
                        Label(isConversationArchived ? "📤 Unarchive Chat" : "📥 Archive Chat", systemImage: "archivebox")
                    }
                    Divider()
                    Button(role: .destructive) {
                        showClearOrDeleteDialog = true
                    } label: {
                        Label("Clear or Delete Chat…", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(LipslayPalette.ink)
                        .frame(width: 36, height: 36)
                        .background(LipslayPalette.surface2)
                        .clipShape(Circle())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()

            // LOCK-151 Top Pinned Message Banner
            if !pinnedMessagePreview.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(LipslayPalette.coral)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Pinned Message")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(LipslayPalette.coral)
                        Text(pinnedMessagePreview)
                            .font(.system(size: 12))
                            .foregroundColor(LipslayPalette.ink)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        unpinActiveMessage()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(LipslayPalette.subtle)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(LipslayPalette.surface2)
                Divider()
            }

            // LOCK-145 + LOCK-147 Pillar 4: One-time persisted "First-time safety check" banner (auto-hides once conversation is active)
            if showSafetyBanner && messages.count <= 1 && !messages.contains(where: { isMine($0) }) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                        .foregroundColor(LipslayPalette.coral)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("First-time safety check")
                            .font(.labelLarge)
                            .foregroundColor(LipslayPalette.ink)
                        Text("Keep all bookings, address coordination, and payments inside Lipslay for 100% protection.")
                            .font(.labelSmall)
                            .foregroundColor(LipslayPalette.mute)
                    }
                    Spacer()
                    Button {
                        UserDefaults.standard.set(true, forKey: safetyBannerKey)
                        withAnimation { showSafetyBanner = false }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(LipslayPalette.subtle)
                    }
                }
                .padding(12)
                .background(LipslayPalette.surface2)
                Divider()
            }

            ScrollViewReader { proxy in
                ZStack(alignment: .bottomTrailing) {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            let coalesced = coalescedMessages(visibleMessages)
                            ForEach(coalesced) { entry in
                                if !initialUnreadDividerMessageId.isEmpty,
                                   initialUnreadCountSnapshot > 0,
                                   messageActionIdentifier(entry.message) == initialUnreadDividerMessageId {
                                    Text("\(initialUnreadCountSnapshot) Unread Message\(initialUnreadCountSnapshot == 1 ? "" : "s")")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 5)
                                        .background(LipslayPalette.navBlue)
                                        .clipShape(Capsule())
                                        .padding(.vertical, 4)
                                }
                                if let dateHeader = entry.dateSeparator {
                                    Text(dateHeader)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundColor(LipslayPalette.mute)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 4)
                                        .background(LipslayPalette.surface2)
                                        .clipShape(Capsule())
                                        .padding(.vertical, 4)
                                }
                                if entry.missedCallCount > 0 {
                                    Button {
                                        if entry.isVideoMissedCall { startVideoCall() } else { startCall() }
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: entry.isVideoMissedCall ? "video.slash.fill" : "phone.down.fill")
                                                .foregroundColor(LipslayPalette.danger)
                                            Text(entry.missedCallLabel)
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundColor(LipslayPalette.danger)
                                        }
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 9)
                                        .background(LipslayPalette.danger.opacity(0.10))
                                        .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .id(entry.id)
                                } else {
                                    let _ = starRefreshTick
                                    let msgKey = messageActionIdentifier(entry.message)
                                    MessageRow(
                                        item: entry.message,
                                        isMine: isMine(entry.message),
                                        isStarred: CustomerStarredStore.isStarred(msgKey) || entry.message.bool("is_starred") || entry.message.bool("starred"),
                                        canEdit: canEditWithin15Minutes(entry.message),
                                        openedViewOnceIds: openedViewOnceIds,
                                        onReact: { emoji in react(to: entry.message, emoji: emoji) },
                                        onReply: { msgText in
                                            let senderName = isMine(entry.message) ? "You" : peerDisplayName
                                            replyTarget = ChatReplyTarget(
                                                id: entry.message.int("id"),
                                                uuid: msgKey,
                                                senderName: senderName,
                                                preview: msgText
                                            )
                                        },
                                        onStar: { msgText in toggleStar(entry.message, preview: msgText) },
                                        onPin: { msgText in pinMessage(entry.message, preview: msgText) },
                                        onEdit: { msgText in
                                            guard canEditWithin15Minutes(entry.message) else { return }
                                            editingMessageId = msgKey
                                            text = msgText
                                        },
                                        onForward: { msgText in forwardingMessageText = msgText },
                                        onOpenMedia: { url, title in
                                            lightboxItem = CustomerLightboxItem(url: url, title: title.isEmpty ? peerDisplayName : title)
                                        },
                                        onOpenViewOnce: { msgId, url, isVid in
                                            activeViewOnceTarget = CustomerViewOnceTarget(
                                                messageId: msgId,
                                                mediaUrl: url,
                                                isVideo: isVid
                                            )
                                        },
                                        onDeleteForMe: { deleteMessageForMe(entry.message) },
                                        onDelete: { deleteMessage(entry.message) },
                                        onPollVoted: {
                                            Task { await load(deltaOnly: false) }
                                        },
                                        showGroupSenderDM: isGroupConversation && !hideMemberContacts,
                                        isOpeningDirectChat: isOpeningDirectChat,
                                        onTapSenderToDM: { sId, sPhone, sName in
                                            Task { await openDirectMessage(senderId: sId, senderPhone: sPhone, senderName: sName) }
                                        },
                                        onRetryFailed: { failedMsg in
                                            retryFailedMessage(failedMsg)
                                        }
                                    )
                                    .id(entry.id)
                                    .onAppear {
                                        if entry.id == coalesced.last?.id || (coalesced.count >= 2 && entry.id == coalesced[coalesced.count - 2].id) {
                                            showScrollToBottomButton = false
                                            unreadBelowCount = 0
                                        } else {
                                            showScrollToBottomButton = true
                                        }
                                    }
                                }
                            }
                        }
                        .padding(16)
                    }
                    .onChange(of: visibleMessages.count) { oldCount, newCount in
                        let coalesced = coalescedMessages(visibleMessages)
                        if let lastEntry = coalesced.last {
                            if showScrollToBottomButton && newCount > oldCount {
                                unreadBelowCount += (newCount - oldCount)
                            } else {
                                proxy.scrollTo(lastEntry.id, anchor: .bottom)
                            }
                        }
                    }

                    // LOCK-151 Floating Scroll-to-Bottom Button with Unread Counter Badge
                    if showScrollToBottomButton {
                        Button {
                            let coalesced = coalescedMessages(visibleMessages)
                            if let lastEntry = coalesced.last {
                                withAnimation {
                                    proxy.scrollTo(lastEntry.id, anchor: .bottom)
                                    showScrollToBottomButton = false
                                    unreadBelowCount = 0
                                }
                            }
                        } label: {
                            ZStack(alignment: .topTrailing) {
                                Circle()
                                    .fill(LipslayPalette.surface2)
                                    .frame(width: 40, height: 40)
                                    .shadow(color: .black.opacity(0.18), radius: 5, y: 2)
                                    .overlay(
                                        Image(systemName: "chevron.down")
                                            .font(.system(size: 15, weight: .bold))
                                            .foregroundColor(LipslayPalette.ink)
                                    )
                                if unreadBelowCount > 0 {
                                    Text("\(unreadBelowCount)")
                                        .font(.system(size: 10, weight: .heavy))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(LipslayPalette.coral)
                                        .clipShape(Capsule())
                                        .offset(x: 4, y: -4)
                                }
                            }
                        }
                        .padding(14)
                    }
                }
            }

            if let attErr = attachmentErrorBanner {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(LipslayPalette.danger)
                    Text(attErr)
                        .font(.caption)
                        .foregroundColor(LipslayPalette.danger)
                    Spacer()
                    Button { attachmentErrorBanner = nil } label: {
                        Image(systemName: "xmark")
                            .font(.caption2)
                            .foregroundColor(LipslayPalette.mute)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(LipslayPalette.danger.opacity(0.1))
            }

            if let reply = replyTarget {
                HStack {
                    Rectangle()
                        .fill(LipslayPalette.coral)
                        .frame(width: 3, height: 34)
                        .clipShape(Capsule())
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Replying to \(reply.senderName)")
                            .font(.labelSmall.weight(.bold))
                            .foregroundColor(LipslayPalette.coral)
                        Text(reply.preview)
                            .font(.bodySmall)
                            .foregroundColor(LipslayPalette.mute)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        replyTarget = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(LipslayPalette.mute)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(LipslayPalette.surface2)
            }

            if editingMessageId != nil {
                HStack {
                    Image(systemName: "pencil")
                        .foregroundColor(LipslayPalette.coral)
                    Text("Editing message")
                        .font(.labelSmall)
                        .foregroundColor(LipslayPalette.coral)
                    Spacer()
                    Button {
                        editingMessageId = nil
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(LipslayPalette.mute)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(LipslayPalette.surface2)
            }

            if !scheduledMessages.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(LipslayPalette.navBlue)
                    Text("\(scheduledMessages.count) scheduled message\(scheduledMessages.count == 1 ? "" : "s") · Next: \(scheduledMessages[0].scheduledAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(LipslayPalette.ink)
                        .lineLimit(1)
                    Spacer()
                    Button("Manage") {
                        showScheduledOutboxSheet = true
                    }
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(LipslayPalette.coral)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(LipslayPalette.surface2)
                Divider()
            }

            // Active Live Location banner (survives Realtime disconnects — stops only on explicit user action or expiry)
            if isSharingLiveLocation {
                HStack(spacing: 8) {
                    Image(systemName: "location.fill")
                        .foregroundColor(.white)
                    Text("Sharing Live Location")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white)
                    if let exp = liveLocationExpiresAt {
                        Text("until \(exp.formatted(date: .omitted, time: .shortened))")
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.85))
                    }
                    Spacer()
                    Button("Stop") {
                        stopLiveLocationSharing()
                    }
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.28))
                    .clipShape(Capsule())
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(LipslayPalette.emerald)
            }

            // LOCK-151 Hands-Free Voice Recording Lock + Pause/Resume + 16-bar live waveform
            if isRecordingVoice {
                voiceRecordingOverlayBar
            } else {
                // Composer Bar with 0.5x–3x Studio Camera, View-Once Toggle, Gallery, Document Upload & Voice Note
                VStack(spacing: 4) {
                    if isViewOnceEnabled {
                        HStack(spacing: 6) {
                            Image(systemName: "1.circle.fill")
                                .foregroundColor(LipslayPalette.coral)
                            Text("View-Once enabled for your next photo or video")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(LipslayPalette.coral)
                            Spacer()
                            Button("Turn Off") {
                                isViewOnceEnabled = false
                            }
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(LipslayPalette.mute)
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 4)
                    }

                    HStack(spacing: 6) {
                        Button {
                            showCameraStudio = true
                        } label: {
                            Image(systemName: "camera.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(width: 34, height: 34)
                                .background(LipslayPalette.coral)
                                .clipShape(Circle())
                        }

                        PhotosPicker(selection: $selectedPhotoItem, matching: .any(of: [.images, .videos])) {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(LipslayPalette.navBlue)
                                .frame(width: 34, height: 34)
                                .background(LipslayPalette.surface2)
                                .clipShape(Circle())
                        }
                        .onChange(of: selectedPhotoItem) { _, newItem in
                            guard let newItem else { return }
                            let sendAsViewOnce = isViewOnceEnabled
                            isViewOnceEnabled = false
                            Task {
                                if let data = try? await newItem.loadTransferable(type: Data.self) {
                                    let isVid = newItem.supportedContentTypes.contains(where: { $0.conforms(to: .movie) })
                                    await sendMediaAttachment(
                                        data: data,
                                        mimeType: isVid ? "video/mp4" : "image/jpeg",
                                        ext: isVid ? "mp4" : "jpg",
                                        viewOnce: sendAsViewOnce
                                    )
                                }
                                selectedPhotoItem = nil
                            }
                        }

                        Menu {
                            Button {
                                showCreatePollSheet = true
                            } label: {
                                Label("Create Poll", systemImage: "chart.bar.doc.horizontal")
                            }
                            Button {
                                showScheduleMessageSheet = true
                            } label: {
                                Label("Schedule Message", systemImage: "calendar.badge.clock")
                            }
                            if !scheduledMessages.isEmpty {
                                Button {
                                    showScheduledOutboxSheet = true
                                } label: {
                                    Label("Scheduled Outbox (\(scheduledMessages.count))", systemImage: "clock.arrow.circlepath")
                                }
                            }
                            Divider()
                            Button {
                                isViewOnceEnabled.toggle()
                            } label: {
                                Label(
                                    isViewOnceEnabled ? "View-Once: ON" : "View-Once Media",
                                    systemImage: isViewOnceEnabled ? "1.circle.fill" : "1.circle"
                                )
                            }
                            Button {
                                showLocationShareSheet = true
                            } label: {
                                Label("Share Location", systemImage: "location.fill")
                            }
                            Button {
                                showDocumentImporter = true
                            } label: {
                                Label("Attach Document", systemImage: "paperclip")
                            }
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundColor(isViewOnceEnabled ? LipslayPalette.coral : LipslayPalette.navBlue)
                                .frame(width: 34, height: 34)
                                .background(LipslayPalette.surface2)
                                .clipShape(Circle())
                        }

                        TextField("Message…", text: $text, axis: .vertical)
                            .lineLimit(1...4)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(LipslayPalette.surface2)
                            .clipShape(Capsule())
                            .onChange(of: text) { _, newValue in
                                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                                RealtimeChatClient.shared.sendClientTyping(
                                    conversationId: convId,
                                    conversationUuid: uuid,
                                    isTyping: !trimmed.isEmpty,
                                    isRecording: false
                                )
                                if editingMessageId == nil {
                                    if trimmed.isEmpty {
                                        UserDefaults.standard.removeObject(forKey: draftStorageKey)
                                    } else {
                                        UserDefaults.standard.set(trimmed, forKey: draftStorageKey)
                                    }
                                }
                            }

                        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSendingPhoto {
                            // 1-Touch Hold-to-Record / Slide-Left-to-Cancel / Slide-Up-to-Lock Voice Note Gesture
                            ZStack {
                                Circle()
                                    .fill(isPressingMicGesture ? LipslayPalette.coral : LipslayPalette.surface2)
                                    .frame(width: 38, height: 38)
                                Image(systemName: "mic.fill")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundColor(isPressingMicGesture ? .white : LipslayPalette.coral)
                            }
                            .scaleEffect(isPressingMicGesture ? 1.16 : 1.0)
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        micDragOffset = value.translation
                                        if !isPressingMicGesture {
                                            isPressingMicGesture = true
                                            Task {
                                                if await voiceRecorder.startRecording() {
                                                    guard isViewActive else {
                                                        voiceRecorder.cancelRecording()
                                                        return
                                                    }
                                                    isRecordingVoice = true
                                                    isVoiceLocked = false
                                                    isVoicePaused = false
                                                    RealtimeChatClient.shared.sendClientTyping(
                                                        conversationId: convId,
                                                        conversationUuid: uuid,
                                                        isTyping: false,
                                                        isRecording: true
                                                    )
                                                }
                                            }
                                        } else if isRecordingVoice && !isVoiceLocked {
                                            if value.translation.width < -75 {
                                                voiceRecorder.cancelRecording()
                                                isRecordingVoice = false
                                                isPressingMicGesture = false
                                                micDragOffset = .zero
                                            } else if value.translation.height < -48 {
                                                isVoiceLocked = true
                                            }
                                        }
                                    }
                                    .onEnded { value in
                                        let wasPressing = isPressingMicGesture
                                        isPressingMicGesture = false
                                        micDragOffset = .zero
                                        guard wasPressing, isRecordingVoice else { return }
                                        // Short tap (< 1s) keeps hands-free overlay open; hold-and-release (>= 1s) sends immediately unless locked
                                        if isVoiceLocked || voiceRecorder.elapsedSeconds < 1 {
                                            isVoiceLocked = true
                                        } else if value.translation.width > -75 {
                                            sendVoiceNote()
                                        }
                                    }
                            )
                        } else {
                            Button(action: send) {
                                Circle()
                                    .fill(LipslayPalette.coral)
                                    .frame(width: 38, height: 38)
                                    .overlay(
                                        Group {
                                            if isSendingPhoto {
                                                ProgressView().tint(.white)
                                            } else {
                                                Image(systemName: editingMessageId != nil ? "checkmark" : "arrow.up")
                                                    .font(.system(size: 15, weight: .bold))
                                                    .foregroundColor(.white)
                                            }
                                        }
                                    )
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
                .background(LipslayPalette.pageBg)
            }
        }
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .fileImporter(
            isPresented: $showDocumentImporter,
            allowedContentTypes: [.pdf, .plainText, .commaSeparatedText, .zip, .data, .item],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let fileUrl = urls.first {
                Task { await sendDocumentAttachment(fileUrl: fileUrl) }
            }
        }
        .sheet(isPresented: $showContactProfileSheet, onDismiss: {
            if let pending = pendingLightboxItem {
                lightboxItem = pending
                pendingLightboxItem = nil
            }
        }) {
            CustomerContactProfileSheet(
                userId: peerUserId,
                fallbackName: peerDisplayName,
                fallbackAvatar: peerAvatar,
                onOpenLightbox: { url, title in
                    pendingLightboxItem = CustomerLightboxItem(url: url, title: title)
                    showContactProfileSheet = false
                }
            )
        }
        .sheet(isPresented: $showSocialSlideSheet) {
            UserProfileSlideSheetView(
                userId: peerUserId,
                fallbackName: peerDisplayName,
                fallbackAvatar: peerAvatar
            )
        }
        .sheet(isPresented: $showLocationShareSheet) {
            ChatShareLocationSheet { lat, lng, label in
                Task { await sendLocationMessage(latitude: lat, longitude: lng, label: label) }
            }
        }
        .sheet(isPresented: $showGroupAdminSheet) {
            CustomerGroupAdminSettingsSheet(conversation: conversation, groupUuid: uuid)
        }
        .sheet(isPresented: $showStarredSheet) {
            StarredMessagesView { _, _ in
                showStarredSheet = false
            }
        }
        .sheet(isPresented: $showCreatePollSheet) {
            CustomerCreatePollSheet { question, options, allowMultiple in
                Task {
                    await sendPollMessage(question: question, options: options, allowMultiple: allowMultiple)
                }
            }
        }
        .sheet(isPresented: $showScheduleMessageSheet) {
            CustomerScheduleMessageSheet(initialText: text) { scheduledText, fireDate in
                scheduleOutgoingMessage(text: scheduledText, at: fireDate)
            }
        }
        .sheet(isPresented: $showScheduledOutboxSheet) {
            CustomerScheduledMessagesSheet(
                items: scheduledMessages,
                onSendNow: { item in
                    Task { await dispatchScheduledItem(item) }
                },
                onCancelItem: { item in
                    cancelScheduledItem(item)
                }
            )
        }
        .sheet(isPresented: $showMediaDocsLinksSheet) {
            CustomerThreadMediaDocsLinksSheet(
                convId: convId,
                messages: visibleMessages,
                peerName: peerDisplayName,
                onOpenMedia: { url, title in
                    showMediaDocsLinksSheet = false
                    lightboxItem = CustomerLightboxItem(url: url, title: title)
                }
            )
        }
        .sheet(isPresented: $showE2EESafetySheet) {
            CustomerE2EESafetyNumberSheet(peerName: peerDisplayName, peerUserId: peerUserId)
        }
        .sheet(isPresented: Binding(
            get: { forwardingMessageText != nil },
            set: { if !$0 { forwardingMessageText = nil } }
        )) {
            CustomerForwardMessagePickerSheet(messageText: forwardingMessageText ?? "") {
                forwardingMessageText = nil
            }
        }
        .fullScreenCover(item: $lightboxItem) { item in
            CustomerMediaLightboxSheet(mediaUrl: item.url, title: item.title)
        }
        .fullScreenCover(isPresented: $showCameraStudio) {
            LipslayCameraStudioView(initialMode: .photo, allowVideo: true) { media in
                let sendAsViewOnce = isViewOnceEnabled
                isViewOnceEnabled = false
                let ext = media.kind == .video ? "mp4" : "jpg"
                Task {
                    await sendMediaAttachment(
                        data: media.data,
                        mimeType: media.mimeType,
                        ext: ext,
                        viewOnce: sendAsViewOnce
                    )
                }
            }
        }
        .fullScreenCover(item: $activeViewOnceTarget) { target in
            CustomerViewOnceViewerSheet(target: target) { openedId in
                markViewOnceOpened(openedId)
            }
        }
        .sheet(item: $activeDirectDmItem) { item in
            NavigationStack {
                ChatThreadView(conversation: item.conversation)
            }
        }
        .confirmationDialog(
            "Clear or Delete Chat?",
            isPresented: $showClearOrDeleteDialog,
            titleVisibility: .visible
        ) {
            Button("Clear Messages", role: .destructive) {
                clearChatHistory()
            }
            Button("Delete Chat", role: .destructive) {
                deleteWholeChat()
            }
            Button("Cancel", role: .cancel) {}
        }
        .onAppear {
            isViewActive = true
        }
        .onDisappear {
            isViewActive = false
            NotificationCenter.default.post(name: .lipslayStopVoiceNotePlayback, object: nil)
            RealtimeChatClient.shared.unsubscribeConversation(id: convId, uuid: uuid)
            voiceRecorder.cancelRecording()
            isRecordingVoice = false
            isVoiceLocked = false
            isVoicePaused = false
            isPressingMicGesture = false
        }
        .onReceive(RealtimeChatClient.shared.conversationEventSubject) { envelope in
            handleRealtimeThreadEnvelope(envelope)
        }
        .onReceive(RealtimeChatClient.shared.messageDeletedSubject) { payload in
            let delId = payload.int("message_id", default: payload.int("id"))
            let delUuid = payload.string("message_uuid", default: payload.string("uuid"))
            if delId > 0 || !delUuid.isEmpty {
                messages = messages.map { m in
                    let mid = m.int("id")
                    let muuid = m.string("uuid")
                    if (delId > 0 && mid == delId) || (!delUuid.isEmpty && muuid == delUuid) {
                        var dict = m.object ?? [:]
                        dict["message"] = "This message was deleted"
                        dict["body"] = "This message was deleted"
                        dict["is_deleted"] = true
                        dict["media_url"] = ""
                        return LipslayJSON(dict)
                    }
                    return m
                }
            }
        }
        .task {
            if lockedPeerName.isEmpty {
                lockedPeerName = peerDisplayName
            }
            hideMemberContacts = conversation.bool("hide_member_contacts")
                || uuid.lowercased().hasPrefix("wa_lead_")
            if isGroupConversation && hideMemberContacts == false && conversation.object?["hide_member_contacts"] == nil {
                if let info = try? await api.get("/messenger/groups/\(uuid)") {
                    let g = info.json("group").object != nil ? info.json("group") : info
                    hideMemberContacts = g.bool("hide_member_contacts")
                }
            }
            deletedForMeIds = Set(UserDefaults.standard.stringArray(forKey: deletedForMeStorageKey) ?? [])
            if text.isEmpty, let savedDraft = UserDefaults.standard.string(forKey: draftStorageKey), !savedDraft.isEmpty {
                text = savedDraft
            }
            if let savedPin = UserDefaults.standard.string(forKey: pinStorageKey), !savedPin.isEmpty {
                pinnedMessagePreview = savedPin
            }
            let savedTimer = UserDefaults.standard.string(forKey: "disappearing_\(uuid)")
                ?? conversation.string("disappearing_timer")
            if !savedTimer.isEmpty && savedTimer != "off" {
                disappearingTimer = savedTimer
            }
            let snapUnread = conversation.int("unread_count") + conversation.int("unread")
            if snapUnread > 0 {
                initialUnreadCountSnapshot = snapUnread
            }
            showSafetyBanner = !UserDefaults.standard.bool(forKey: safetyBannerKey)
            scheduledMessages = CustomerScheduledMessageOutbox.pending(forConversationKey: uuid)
            await processDueScheduledMessages()
            RealtimeChatClient.shared.subscribeConversation(id: convId, uuid: uuid)
            await load(deltaOnly: false)
            await acknowledgeDeliveredAndRead()

            // Foreground-gated `after_id` delta sync only (zero background 3.5s polling!)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                if Task.isCancelled { break }
                if ApiClient.isAppInForeground {
                    await processDueScheduledMessages()
                    await load(deltaOnly: true)
                }
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if Task.isCancelled { break }
                if ApiClient.isAppInForeground {
                    await processDueScheduledMessages()
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
    }

    private var isConversationArchived: Bool {
        let current = Set(UserDefaults.standard.stringArray(forKey: "archived_conv_ids") ?? [])
        return current.contains(uuid)
    }

    private var disappearingTimerLabel: String {
        switch disappearingTimer {
        case "24h": return "24h"
        case "7d": return "7d"
        case "90d": return "90d"
        default: return disappearingTimer
        }
    }

    private func updateDisappearingTimer(_ value: String) {
        disappearingTimer = value
        if value.isEmpty {
            UserDefaults.standard.removeObject(forKey: "disappearing_\(uuid)")
        } else {
            UserDefaults.standard.set(value, forKey: "disappearing_\(uuid)")
        }
        Task {
            _ = try? await api.post("/messenger/conversations/\(uuid)/disappearing", [
                "disappearing_timer": value.isEmpty ? "off" : value
            ])
        }
    }

    private var visibleMessages: [LipslayJSON] {
        messages.filter { !deletedForMeIds.contains(messageActionIdentifier($0)) }
    }

    private func messageActionIdentifier(_ msg: LipslayJSON) -> String {
        let u = msg.string("uuid")
        return u.isEmpty ? msg.string("id") : u
    }

    private func canEditWithin15Minutes(_ msg: LipslayJSON) -> Bool {
        guard isMine(msg) else { return false }
        let rawCreated = msg.string("created_at")
        if rawCreated.isEmpty { return true }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let dt = iso.date(from: rawCreated) {
            return Date().timeIntervalSince(dt) <= 900
        }
        let isoBasic = ISO8601DateFormatter()
        if let dt = isoBasic.date(from: rawCreated) {
            return Date().timeIntervalSince(dt) <= 900
        }
        let sqlFmt = DateFormatter()
        sqlFmt.dateFormat = "yyyy-MM-dd HH:mm:ss"
        sqlFmt.timeZone = TimeZone(identifier: "Asia/Dubai") ?? .current
        if let dt = sqlFmt.date(from: String(rawCreated.prefix(19))) {
            return Date().timeIntervalSince(dt) <= 900
        }
        return true
    }

    private func toggleConversationArchive() {
        var current = Set(UserDefaults.standard.stringArray(forKey: "archived_conv_ids") ?? [])
        let nextArchived: Bool
        if current.contains(uuid) {
            current.remove(uuid)
            nextArchived = false
        } else {
            current.insert(uuid)
            nextArchived = true
        }
        UserDefaults.standard.set(Array(current), forKey: "archived_conv_ids")
        Task {
            _ = try? await api.post("/messenger/conversations/\(uuid)/archive", ["archived": nextArchived])
            if convId > 0 {
                _ = try? await api.post("/v1/chat/conversations/\(convId)/archive", ["archived": nextArchived])
            }
        }
    }

    private func acknowledgeDeliveredAndRead() async {
        if !uuid.isEmpty {
            _ = try? await api.post("/messenger/conversations/\(uuid)/delivered", [:])
            _ = try? await api.post("/messenger/read", ["uuid": uuid, "conversation_uuid": uuid])
        }
        if convId > 0 {
            _ = try? await api.post("/v1/chat/conversations/\(convId)/read", [:])
        }
    }

    private func handleRealtimeThreadEnvelope(_ envelope: RealtimeChatClient.RealtimeEnvelope) {
        let ev = envelope.event
        let payload = envelope.payload

        if ["MessengerTyping", "TypingEvent", "typing", "client-typing", "client-recording", "messenger.typing"].contains(ev) {
            let senderId = payload.int("sender_id", default: payload.int("user_id"))
            if senderId == 0 || senderId != session.userId {
                peerIsRecording = payload.bool("is_recording") || ev == "client-recording"
                peerIsTyping = payload.bool("is_typing", default: !peerIsRecording)
                Task {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    await MainActor.run {
                        self.peerIsTyping = false
                        self.peerIsRecording = false
                    }
                }
            }
            return
        }

        if ["MessageSent", "message.sent", "messenger.message.sent", "MessengerMessageSent"].contains(ev) {
            let msgObj = payload.json("message").object != nil ? payload.json("message") : payload
            let incomingKey = messageActionIdentifier(msgObj)
            if !incomingKey.isEmpty, !messages.contains(where: { messageActionIdentifier($0) == incomingKey }) {
                messages.append(msgObj)
            } else {
                Task { await load(deltaOnly: true) }
            }
            peerIsTyping = false
            peerIsRecording = false
            Task { await acknowledgeDeliveredAndRead() }
            return
        }

        if ["MessageRead", "message.read", "MessengerMessageRead", "messenger.message.read", "messenger.message.delivered",
            "messenger.message.updated", "MessageUpdated", "messenger.message.reacted", "messenger.message.deleted", "messenger.message.edited"].contains(ev) {
            Task { await load(deltaOnly: false) }
        }
    }

    private func clearChatHistory() {
        messages.removeAll()
        Task {
            if convId > 0 {
                _ = try? await api.post("/v1/chat/conversations/\(convId)/clear", [:])
                _ = try? await api.delete("/v1/chat/conversations/\(convId)/messages")
            }
            if !uuid.isEmpty {
                _ = try? await api.post("/messenger/conversations/\(uuid)/clear", [:])
            }
        }
    }

    private func deleteWholeChat() {
        Task {
            if convId > 0 {
                _ = try? await api.delete("/v1/chat/conversations/\(convId)")
                _ = try? await api.post("/v1/chat/conversations/\(convId)/delete", [:])
            }
            if !uuid.isEmpty {
                _ = try? await api.delete("/messenger/conversations/\(uuid)")
            }
            await MainActor.run { dismiss() }
        }
    }

    private func pinMessage(_ msg: LipslayJSON, preview: String) {
        let mid = msg.string("uuid").isEmpty ? msg.string("id") : msg.string("uuid")
        pinnedMessageId = mid
        pinnedMessagePreview = preview
        UserDefaults.standard.set(preview, forKey: pinStorageKey)
        guard !mid.isEmpty else { return }
        Task {
            _ = try? await api.post("/messenger/conversations/\(uuid)/messages/\(mid)/pin", ["pin": true])
        }
    }

    private func unpinActiveMessage() {
        let mid = pinnedMessageId
        pinnedMessageId = ""
        pinnedMessagePreview = ""
        UserDefaults.standard.removeObject(forKey: pinStorageKey)
        guard !mid.isEmpty else { return }
        Task {
            _ = try? await api.delete("/messenger/conversations/\(uuid)/pin")
        }
    }

    @ViewBuilder
    private var voiceRecordingOverlayBar: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(isVoicePaused ? Color.orange : Color.red)
                .frame(width: 10, height: 10)
            Text(String(format: "%d:%02d", voiceRecorder.elapsedSeconds / 60, voiceRecorder.elapsedSeconds % 60))
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundColor(LipslayPalette.ink)

            HStack(spacing: 2) {
                ForEach(0..<voiceRecorder.levels.count, id: \.self) { idx in
                    let h: CGFloat = isVoicePaused ? 5.0 : voiceRecorder.levels[idx]
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(LipslayPalette.coral)
                        .frame(width: 2.5, height: h)
                }
            }
            .frame(height: 24)

            Spacer()

            Button {
                isVoiceLocked.toggle()
            } label: {
                Image(systemName: isVoiceLocked ? "lock.fill" : "lock.open")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(isVoiceLocked ? LipslayPalette.coral : LipslayPalette.mute)
                    .frame(width: 30, height: 30)
                    .background(LipslayPalette.surface2)
                    .clipShape(Circle())
            }

            Button {
                isVoicePaused.toggle()
                voiceRecorder.setPaused(isVoicePaused)
            } label: {
                Image(systemName: isVoicePaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(LipslayPalette.ink)
                    .frame(width: 30, height: 30)
                    .background(LipslayPalette.surface2)
                    .clipShape(Circle())
            }

            Button(role: .destructive) {
                voiceRecorder.cancelRecording()
                isRecordingVoice = false
                isVoiceLocked = false
                isVoicePaused = false
            } label: {
                Image(systemName: "trash.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(LipslayPalette.danger)
                    .frame(width: 30, height: 30)
            }

            Button {
                sendVoiceNote()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 28))
                    .foregroundColor(LipslayPalette.coral)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(LipslayPalette.pageBg)
    }

    private func sendVoiceNote() {
        let recorded = voiceRecorder.finishRecording()
        isRecordingVoice = false
        isVoiceLocked = false
        isVoicePaused = false

        guard let recorded, !recorded.data.isEmpty else { return }
        let dur = max(1, recorded.duration)
        let filename = "voice_\(Int(Date().timeIntervalSince1970)).m4a"
        let label = "🎤 Voice Note (\(String(format: "%d:%02d", dur / 60, dur % 60)))"

        Task {
            isSendingPhoto = true
            defer { isSendingPhoto = false }
            let extras: [String: String] = [
                "type": "audio",
                "duration": "\(dur)",
                "message": label,
                "body": label
            ]
            var uploaded = false
            if convId > 0 {
                if (try? await api.postMultipart(
                    "/v1/chat/conversations/\(convId)/messages",
                    fileData: recorded.data,
                    filename: filename,
                    fieldName: "audio",
                    mimeType: "audio/mp4",
                    extras: extras
                )) != nil {
                    uploaded = true
                }
            }
            if !uploaded {
                _ = try? await api.postMultipart(
                    "/messenger/conversations/\(uuid)/messages",
                    fileData: recorded.data,
                    filename: filename,
                    fieldName: "file",
                    mimeType: "audio/mp4",
                    extras: extras
                )
            }
            await load(deltaOnly: false)
        }
    }

    private func markViewOnceOpened(_ messageId: String) {
        guard !messageId.isEmpty else { return }
        Task {
            do {
                _ = try await api.post("/v1/chat/messages/\(messageId)/view-once", [:])
                if openedViewOnceIds.insert(messageId).inserted {
                    UserDefaults.standard.set(Array(openedViewOnceIds), forKey: "opened_view_once_msg_ids")
                }
                await load(deltaOnly: false)
            } catch {
                attachmentErrorBanner = (error as? ApiError)?.message ?? "Could not confirm view-once media state."
            }
        }
    }

    private func sendDocumentAttachment(fileUrl: URL) async {
        let accessed = fileUrl.startAccessingSecurityScopedResource()
        defer { if accessed { fileUrl.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: fileUrl) else { return }
        guard data.count <= 80 * 1024 * 1024 else {
            attachmentErrorBanner = "Document exceeds the 80 MB limit."
            return
        }
        let filename = fileUrl.lastPathComponent
        isSendingPhoto = true
        defer { isSendingPhoto = false }
        if convId > 0 {
            _ = try? await api.postMultipart(
                "/v1/chat/conversations/\(convId)/messages",
                fileData: data,
                filename: filename,
                fieldName: "file",
                mimeType: "application/octet-stream",
                extras: ["type": "file", "message": "📄 \(filename)", "body": "📄 \(filename)"]
            )
        } else {
            _ = try? await api.postMultipart(
                "/messenger/conversations/\(uuid)/messages",
                fileData: data,
                filename: filename,
                fieldName: "file",
                mimeType: "application/octet-stream",
                extras: ["type": "file", "message": "📄 \(filename)", "body": "📄 \(filename)"]
            )
        }
        await load(deltaOnly: false)
    }

    private func isMine(_ m: LipslayJSON) -> Bool {
        if m.value("is_mine").raw != nil { return m.bool("is_mine") }
        if m.value("mine").raw != nil { return m.bool("mine") }
        if m.value("is_me").raw != nil { return m.bool("is_me") }
        let sid = m.int("sender_id") != 0 ? m.int("sender_id") : m.json("sender").int("id")
        return sid != 0 && sid == session.userId
    }

    // MARK: - LOCK-147 Pillar 4: Coalesced Missed Calls & Today/Yesterday Date Separators (Stable IDs)

    struct CoalescedThreadEntry: Identifiable {
        let id: String
        let message: LipslayJSON
        let dateSeparator: String?
        let missedCallCount: Int
        let isVideoMissedCall: Bool

        var missedCallLabel: String {
            let icon = isVideoMissedCall ? "📹" : "📞"
            let kind = isVideoMissedCall ? "video" : "voice"
            if missedCallCount > 1 {
                return "\(icon) \(missedCallCount) Missed \(kind) calls · Tap to call back"
            }
            return "\(icon) Missed \(kind) call · Tap to call back"
        }
    }

    private func messageDateLabel(_ m: LipslayJSON) -> String {
        let raw = m.string("created_at", default: m.string("created_at_human")).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return "Recent" }
        let lower = raw.lowercased()
        if lower.contains("today") || lower.contains("just now") || lower.contains("ago") { return "Today" }
        if lower.contains("yesterday") { return "Yesterday" }

        let dubaiTz = TimeZone(identifier: "Asia/Dubai") ?? .current
        var parsedDate: Date? = nil
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        parsedDate = isoFrac.date(from: raw)
        if parsedDate == nil {
            parsedDate = ISO8601DateFormatter().date(from: raw)
        }
        if parsedDate == nil {
            let sql = DateFormatter()
            sql.dateFormat = "yyyy-MM-dd HH:mm:ss"
            sql.timeZone = dubaiTz
            parsedDate = sql.date(from: String(raw.prefix(19)))
        }
        if let dt = parsedDate {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = dubaiTz
            if cal.isDateInToday(dt) { return "Today" }
            if cal.isDateInYesterday(dt) { return "Yesterday" }
            let dayFmt = DateFormatter()
            dayFmt.dateFormat = "MMM d, yyyy"
            dayFmt.timeZone = dubaiTz
            return dayFmt.string(from: dt)
        }
        let dayPrefix = String(raw.prefix(10))
        if dayPrefix.count == 10 && dayPrefix.contains("-") {
            return dayPrefix
        }
        return raw
    }

    private func coalescedMessages(_ list: [LipslayJSON]) -> [CoalescedThreadEntry] {
        var result: [CoalescedThreadEntry] = []
        var lastDate: String? = nil
        var i = 0
        while i < list.count {
            let m = list[i]
            let dLabel = messageDateLabel(m)
            let sep: String? = (dLabel != lastDate) ? dLabel : nil
            lastDate = dLabel

            let baseId = !m.string("uuid").isEmpty ? m.string("uuid") : (!m.string("id").isEmpty ? m.string("id") : "idx_\(i)")
            let text = (m.string("message").isEmpty ? m.string("body") : m.string("message")).lowercased()
            let isMissed = text.contains("missed voice call") || text.contains("missed video call") || m.string("type").lowercased() == "missed_call"
            if isMissed {
                let isVid = text.contains("video")
                var count = 1
                var j = i + 1
                while j < list.count {
                    let nextM = list[j]
                    let nextText = (nextM.string("message").isEmpty ? nextM.string("body") : nextM.string("message")).lowercased()
                    let nextMissed = nextText.contains("missed voice call") || nextText.contains("missed video call") || nextM.string("type").lowercased() == "missed_call"
                    let nextVid = nextText.contains("video")
                    if nextMissed && nextVid == isVid && messageDateLabel(nextM) == dLabel {
                        count += 1
                        j += 1
                    } else {
                        break
                    }
                }
                result.append(CoalescedThreadEntry(id: "missed_\(baseId)", message: m, dateSeparator: sep, missedCallCount: count, isVideoMissedCall: isVid))
                i = j
            } else {
                result.append(CoalescedThreadEntry(id: "msg_\(baseId)", message: m, dateSeparator: sep, missedCallCount: 0, isVideoMissedCall: false))
                i += 1
            }
        }
        return result
    }

    private func load(deltaOnly: Bool = false) async {
        let lastNumericId = messages.compactMap { $0.int("id") > 0 ? $0.int("id") : nil }.max() ?? 0
        if deltaOnly && lastNumericId > 0 {
            let deltaPath = convId > 0
                ? "/v1/chat/conversations/\(convId)/messages?after_id=\(lastNumericId)"
                : "/messenger/conversations/\(uuid)/messages?after_id=\(lastNumericId)"
            if let deltaObj = try? await api.get(deltaPath) {
                let deltaArr = deltaObj.jsonArray("data").isEmpty ? deltaObj.jsonArray("messages") : deltaObj.jsonArray("data")
                if !deltaArr.isEmpty {
                    var existingKeys = Set(messages.map { messageActionIdentifier($0) })
                    for item in deltaArr {
                        let k = messageActionIdentifier(item)
                        let numId = item.int("id")
                        if numId > 0 && numId <= lastNumericId { continue }
                        if !k.isEmpty && existingKeys.insert(k).inserted {
                            messages.append(item)
                        }
                    }
                    await acknowledgeDeliveredAndRead()
                }
                return
            }
        }

        if !deltaOnly { isLoading = true }
        defer { if !deltaOnly { isLoading = false } }
        if convId > 0, let obj = try? await api.get("/v1/chat/conversations/\(convId)/messages?page=1") {
            let arr = obj.jsonArray("data").isEmpty ? obj.jsonArray("messages") : obj.jsonArray("data")
            if !arr.isEmpty {
                messages = mergeServerMessages(arr)
                assignInitialUnreadDividerIfNeeded(arr)
                if pinnedMessagePreview.isEmpty, let pinned = arr.first(where: { $0.bool("is_pinned") || $0.bool("pinned") }) {
                    pinnedMessagePreview = pinned.string("message").isEmpty ? pinned.string("body") : pinned.string("message")
                }
                return
            }
        }
        do {
            let obj = try await api.get("/messenger/conversations/\(uuid)/messages")
            let arr = obj.jsonArray("messages").isEmpty ? obj.jsonArray("data") : obj.jsonArray("messages")
            messages = mergeServerMessages(arr)
            assignInitialUnreadDividerIfNeeded(arr)
        } catch {
            if messages.isEmpty { messages = [] }
        }
    }

    /// Merges server messages with optimistic local bubbles by `client_id`,
    /// preserving any in-flight `sending` or `failed` bubbles until acknowledged by the server.
    private func mergeServerMessages(_ serverMessages: [LipslayJSON]) -> [LipslayJSON] {
        var serverClientIds = Set<String>()
        var serverKeys = Set<String>()
        for m in serverMessages {
            let cid = m.string("client_id", default: m.json("meta").string("client_id"))
            if !cid.isEmpty { serverClientIds.insert(cid) }
            let key = messageActionIdentifier(m)
            if !key.isEmpty { serverKeys.insert(key) }
        }
        let retainedLocal = messages.filter { m in
            let status = m.string("status").lowercased()
            let isPending = status == "sending" || status == "failed" || m.bool("failed")
            guard isPending else { return false }
            let cid = m.string("client_id", default: m.json("meta").string("client_id"))
            if !cid.isEmpty && serverClientIds.contains(cid) {
                return false
            }
            let key = messageActionIdentifier(m)
            if !key.isEmpty && serverKeys.contains(key) {
                return false
            }
            return true
        }
        return serverMessages + retainedLocal
    }

    /// Opens a direct 1:1 conversation from a group message sender or member row.
    /// Blocks double taps via `isOpeningDirectChat`.
    private func openDirectMessage(senderId: Int, senderPhone: String, senderName: String) async {
        guard !isOpeningDirectChat, !hideMemberContacts else { return }
        guard senderId > 0 || !senderPhone.isEmpty else { return }
        isOpeningDirectChat = true
        defer { isOpeningDirectChat = false }
        activePeerName = senderName

        var resolvedPeerId = senderId
        if resolvedPeerId <= 0 && !senderPhone.isEmpty {
            if let lookup = try? await api.post("/v1/messenger/contacts/check-single", [
                "phone": senderPhone,
                "identifier": senderPhone
            ]) {
                let root = lookup.json("data").object != nil ? lookup.json("data") : lookup
                let userObj = root.json("user")
                let contactObj = root.json("contact")
                resolvedPeerId = userObj.int("id", default: contactObj.int("user_id"))
            }
        }
        guard resolvedPeerId > 0 else { return }

        var payload: [String: Any] = [
            "peer_id": resolvedPeerId,
            "type": "direct"
        ]
        if convId > 0 {
            payload["source_group_id"] = convId
        }
        if let res = try? await api.post("/v1/chat/conversations", payload) {
            let root = res.json("data").object != nil ? res.json("data") : res
            let convObj = root.json("conversation").object != nil ? root.json("conversation") : root
            var dict = convObj.object ?? [:]
            if ((dict["name"] as? String) ?? "").isEmpty { dict["name"] = senderName }
            if ((dict["title"] as? String) ?? "").isEmpty { dict["title"] = senderName }
            if dict["peer_id"] == nil { dict["peer_id"] = resolvedPeerId }
            let dmJson = LipslayJSON(dict)
            let dmKey = !dmJson.string("uuid").isEmpty ? dmJson.string("uuid") : "\(resolvedPeerId)-\(UUID().uuidString)"
            activeDirectDmItem = DirectDmSheetItem(id: dmKey, conversation: dmJson)
        }
    }

    private func assignInitialUnreadDividerIfNeeded(_ arr: [LipslayJSON]) {
        guard initialUnreadDividerMessageId.isEmpty, initialUnreadCountSnapshot > 0 else { return }
        let incoming = arr.filter { !isMine($0) }
        guard !incoming.isEmpty else { return }
        let idx = max(0, incoming.count - initialUnreadCountSnapshot)
        initialUnreadDividerMessageId = messageActionIdentifier(incoming[idx])
    }

    private func send() {
        let rawBody = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawBody.isEmpty else { return }

        if let editId = editingMessageId {
            editingMessageId = nil
            text = ""
            Task {
                _ = try? await api.post("/messenger/conversations/\(uuid)/messages/\(editId)/edit", ["body": rawBody, "message": rawBody])
                await load(deltaOnly: false)
            }
            return
        }

        let currentReply = replyTarget
        replyTarget = nil
        text = ""
        UserDefaults.standard.removeObject(forKey: draftStorageKey)

        let clientId = UUID().uuidString
        var optimisticDict: [String: Any] = [
            "client_id": clientId,
            "uuid": "local_\(clientId)",
            "sender_id": session.userId,
            "message": rawBody,
            "body": rawBody,
            "type": "text",
            "status": "sending",
            "created_at_human": "Sending…"
        ]
        if let r = currentReply {
            if r.id > 0 { optimisticDict["reply_to_id"] = r.id }
            if !r.uuid.isEmpty { optimisticDict["reply_to_uuid"] = r.uuid }
        }
        messages.append(LipslayJSON(optimisticDict))

        Task {
            await dispatchOutgoingText(clientId: clientId, rawBody: rawBody, reply: currentReply)
        }
    }

    private func retryFailedMessage(_ msg: LipslayJSON) {
        let clientId = msg.string("client_id", default: UUID().uuidString)
        let body = msg.string("message").isEmpty ? msg.string("body") : msg.string("message")
        guard !body.isEmpty else { return }
        updateLocalBubble(clientId: clientId, status: "sending", failed: false)
        Task {
            await dispatchOutgoingText(clientId: clientId, rawBody: body, reply: nil)
        }
    }

    private func updateLocalBubble(clientId: String, status: String, failed: Bool) {
        guard let idx = messages.firstIndex(where: { $0.string("client_id") == clientId }) else { return }
        var dict = messages[idx].object ?? [:]
        dict["status"] = status
        dict["failed"] = failed
        if status == "sending" { dict["created_at_human"] = "Sending…" }
        messages[idx] = LipslayJSON(dict)
    }

    private func dispatchOutgoingText(clientId: String, rawBody: String, reply: ChatReplyTarget?) async {
        var payload: [String: Any] = [
            "message": rawBody,
            "body": rawBody,
            "type": "text",
            "client_id": clientId
        ]
        if let r = reply {
            if r.id > 0 { payload["reply_to_id"] = r.id }
            if !r.uuid.isEmpty { payload["reply_to_uuid"] = r.uuid }
        }

        if isBroadcastConversation {
            _ = try? await api.post("/messenger/broadcasts/\(uuid)/send", payload)
        }

        var sent = false
        if convId > 0 {
            if (try? await api.post("/v1/chat/conversations/\(convId)/messages", payload)) != nil {
                sent = true
            }
        }
        if !sent {
            if (try? await api.post("/messenger/conversations/\(uuid)/messages", payload)) != nil {
                sent = true
            }
        }
        if sent {
            await load(deltaOnly: false)
        } else {
            updateLocalBubble(clientId: clientId, status: "failed", failed: true)
        }
    }

    private func sendMediaAttachment(data: Data, mimeType: String, ext: String, viewOnce: Bool) async {
        attachmentErrorBanner = nil
        let maxBytes = 80 * 1024 * 1024 // Strict 80MB attachment guard
        var finalData = data
        var finalMime = mimeType
        var finalExt = ext

        let isVideo = mimeType.hasPrefix("video/") || ext.lowercased() == "mov" || ext.lowercased() == "mp4"
        if isVideo {
            if let compressed = await ChatVideoCompressor.compressTo720pMP4(data: data, inputExt: ext) {
                finalData = compressed
                finalMime = "video/mp4"
                finalExt = "mp4"
            }
        }

        guard finalData.count <= maxBytes else {
            attachmentErrorBanner = "Attachment exceeds the 80 MB limit. Please choose a shorter video or smaller file."
            return
        }

        isSendingPhoto = true
        defer { isSendingPhoto = false }
        let filename = "chat_\(Int(Date().timeIntervalSince1970)).\(finalExt)"
        let label = viewOnce
            ? (isVideo ? "🔒 View-Once Video" : "🔒 View-Once Photo")
            : (isVideo ? "🎬 Video" : "📷 Photo")

        var extras: [String: String] = [
            "type": isVideo ? "video" : "image",
            "message": label,
            "body": label
        ]
        if viewOnce {
            extras["is_view_once"] = "1"
            extras["view_once"] = "1"
        }
        if let r = replyTarget {
            if r.id > 0 { extras["reply_to_id"] = "\(r.id)" }
            replyTarget = nil
        }

        if convId > 0 {
            _ = try? await api.postMultipart(
                "/v1/chat/conversations/\(convId)/messages",
                fileData: finalData,
                filename: filename,
                fieldName: isVideo ? "video" : "image",
                mimeType: finalMime,
                extras: extras
            )
        } else {
            _ = try? await api.postMultipart(
                "/messenger/conversations/\(uuid)/messages",
                fileData: finalData,
                filename: filename,
                fieldName: "file",
                mimeType: finalMime,
                extras: extras
            )
        }
        await load(deltaOnly: false)
    }

    private func sendPollMessage(question: String, options: [String], allowMultiple: Bool) async {
        let lines = options.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        let formattedMessage = "📊 Poll: \(question)\n\(lines)"
        let metaDict: [String: Any] = [
            "type": "poll",
            "question": question,
            "options": options,
            "allow_multiple": allowMultiple
        ]
        let payload: [String: Any] = [
            "message": formattedMessage,
            "body": formattedMessage,
            "type": "poll",
            "question": question,
            "options": options,
            "allow_multiple": allowMultiple,
            "meta": metaDict,
            "poll": metaDict
        ]

        if isBroadcastConversation {
            _ = try? await api.post("/messenger/broadcasts/\(uuid)/send", payload)
        }
        var sent = false
        if convId > 0 {
            if (try? await api.post("/v1/chat/conversations/\(convId)/messages", payload)) != nil {
                sent = true
            }
        }
        if !sent {
            _ = try? await api.post("/messenger/conversations/\(uuid)/messages", payload)
        }
        await load(deltaOnly: false)
    }

    private func scheduleOutgoingMessage(text scheduledBody: String, at fireDate: Date) {
        let item = ScheduledChatMessageItem(
            id: UUID().uuidString,
            conversationKey: uuid,
            convId: convId,
            uuid: uuid,
            isBroadcast: isBroadcastConversation,
            text: scheduledBody,
            scheduledAt: fireDate,
            createdAt: Date()
        )
        CustomerScheduledMessageOutbox.enqueue(item)
        scheduledMessages = CustomerScheduledMessageOutbox.pending(forConversationKey: uuid)
        if text.trimmingCharacters(in: .whitespacesAndNewlines) == scheduledBody {
            text = ""
            UserDefaults.standard.removeObject(forKey: draftStorageKey)
        }
    }

    private func cancelScheduledItem(_ item: ScheduledChatMessageItem) {
        CustomerScheduledMessageOutbox.remove(id: item.id)
        scheduledMessages = CustomerScheduledMessageOutbox.pending(forConversationKey: uuid)
    }

    private func processDueScheduledMessages() async {
        let due = CustomerScheduledMessageOutbox.dueItems(forConversationKey: uuid)
        guard !due.isEmpty else { return }
        for item in due {
            await dispatchScheduledItem(item)
        }
    }

    private func dispatchScheduledItem(_ item: ScheduledChatMessageItem) async {
        CustomerScheduledMessageOutbox.remove(id: item.id)
        scheduledMessages = CustomerScheduledMessageOutbox.pending(forConversationKey: uuid)
        let isoString = ISO8601DateFormatter().string(from: item.scheduledAt)
        let payload: [String: Any] = [
            "message": item.text,
            "body": item.text,
            "type": "text",
            "scheduled_at": isoString
        ]
        if item.isBroadcast {
            _ = try? await api.post("/messenger/broadcasts/\(item.uuid)/send", payload)
        }
        var sent = false
        if item.convId > 0 {
            if (try? await api.post("/v1/chat/conversations/\(item.convId)/messages", payload)) != nil {
                sent = true
            }
        }
        if !sent {
            _ = try? await api.post("/messenger/conversations/\(item.uuid)/messages", payload)
        }
        await load(deltaOnly: false)
    }

    private func sendLocationMessage(latitude: Double, longitude: Double, label: String) async {
        let mapLink = String(format: "https://maps.google.com/?q=%.6f,%.6f", latitude, longitude)
        let body = "📍 \(label.isEmpty ? "Live Location" : label)\n\(mapLink)"
        let payload: [String: Any] = [
            "type": "location",
            "message": body,
            "body": body,
            "latitude": latitude,
            "longitude": longitude,
            "location_label": label
        ]
        var sent = false
        if convId > 0 {
            if (try? await api.post("/v1/chat/conversations/\(convId)/messages", payload)) != nil {
                sent = true
            }
        }
        if !sent {
            _ = try? await api.post("/messenger/conversations/\(uuid)/messages", payload)
        }
        await load(deltaOnly: false)
        // Start resilient HTTP Live Location heartbeat (never cancelled by WebSocket disconnects)
        if label.localizedCaseInsensitiveContains("live") {
            startLiveLocationHeartbeat(latitude: latitude, longitude: longitude, durationMinutes: 30)
        }
    }

    private func startLiveLocationHeartbeat(latitude: Double, longitude: Double, durationMinutes: Int) {
        liveLocationTask?.cancel()
        isSharingLiveLocation = true
        let expiry = Date().addingTimeInterval(TimeInterval(durationMinutes * 60))
        liveLocationExpiresAt = expiry
        let targetUuid = uuid
        liveLocationTask = Task {
            while !Task.isCancelled && Date() < expiry {
                _ = try? await api.post("/messenger/conversations/\(targetUuid)/live-location", [
                    "latitude": latitude,
                    "longitude": longitude,
                    "active": true
                ])
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
            await MainActor.run {
                if self.liveLocationExpiresAt == expiry {
                    self.isSharingLiveLocation = false
                    self.liveLocationExpiresAt = nil
                }
            }
        }
    }

    private func stopLiveLocationSharing() {
        liveLocationTask?.cancel()
        liveLocationTask = nil
        isSharingLiveLocation = false
        liveLocationExpiresAt = nil
        let targetUuid = uuid
        Task {
            _ = try? await api.post("/messenger/conversations/\(targetUuid)/live-location", [
                "active": false
            ])
        }
    }

    private func react(to msg: LipslayJSON, emoji: String) {
        let msgUuid = messageActionIdentifier(msg)
        guard !msgUuid.isEmpty else { return }
        Task {
            _ = try? await api.post("/messenger/conversations/\(uuid)/messages/\(msgUuid)/react", ["emoji": emoji])
            await load(deltaOnly: false)
        }
    }

    private func toggleStar(_ msg: LipslayJSON, preview: String) {
        let msgUuid = messageActionIdentifier(msg)
        guard !msgUuid.isEmpty else { return }
        let sender = isMine(msg) ? "You" : peerDisplayName
        let created = msg.string("created_at_human", default: msg.string("created_at", default: "Saved"))
        let nowStarred = CustomerStarredStore.toggle(
            CustomerStarredStore.Entry(
                id: msgUuid,
                conversationUuid: uuid,
                senderName: sender,
                body: preview.isEmpty ? "Media attachment" : preview,
                createdAt: created
            )
        )
        starRefreshTick += 1
        Task {
            _ = try? await api.post("/messenger/conversations/\(uuid)/messages/\(msgUuid)/star", ["starred": nowStarred])
        }
    }

    private func deleteMessageForMe(_ msg: LipslayJSON) {
        let msgUuid = messageActionIdentifier(msg)
        guard !msgUuid.isEmpty else { return }
        deletedForMeIds.insert(msgUuid)
        UserDefaults.standard.set(Array(deletedForMeIds), forKey: deletedForMeStorageKey)
        Task {
            _ = try? await api.post("/messenger/conversations/\(uuid)/messages/\(msgUuid)/delete-for-me", [:])
        }
    }

    private func deleteMessage(_ msg: LipslayJSON) {
        guard isMine(msg) else { return }
        let msgUuid = messageActionIdentifier(msg)
        guard !msgUuid.isEmpty else { return }
        Task {
            _ = try? await api.post("/messenger/conversations/\(uuid)/messages/\(msgUuid)/delete", [:])
            await load(deltaOnly: false)
        }
    }

    private func startCall() {
        CallCenter.shared.startOutgoingCall(
            chatUuid: uuid,
            peerName: peerDisplayName,
            peerAvatar: peerAvatar,
            video: false
        )
    }

    private func startVideoCall() {
        CallCenter.shared.startOutgoingCall(
            chatUuid: uuid,
            peerName: peerDisplayName,
            peerAvatar: peerAvatar,
            video: true
        )
    }
}

struct MessageRow: View {
    let item: LipslayJSON
    let isMine: Bool
    var isStarred: Bool = false
    var canEdit: Bool = true
    var openedViewOnceIds: Set<String> = []
    var onReact: ((String) -> Void)? = nil
    var onReply: ((String) -> Void)? = nil
    var onStar: ((String) -> Void)? = nil
    var onPin: ((String) -> Void)? = nil
    var onEdit: ((String) -> Void)? = nil
    var onForward: ((String) -> Void)? = nil
    var onOpenMedia: ((String, String) -> Void)? = nil
    var onOpenViewOnce: ((String, String, Bool) -> Void)? = nil
    var onDeleteForMe: (() -> Void)? = nil
    var onDelete: (() -> Void)? = nil
    var onPollVoted: (() -> Void)? = nil
    var showGroupSenderDM: Bool = false
    var isOpeningDirectChat: Bool = false
    var onTapSenderToDM: ((Int, String, String) -> Void)? = nil
    var onRetryFailed: ((LipslayJSON) -> Void)? = nil

    private let internalMetaTypes: Set<String> = ["sync_meta", "booking_card", "call_log", "meta", "system"]

    var body: some View {
        let msgId = !item.string("uuid").isEmpty ? item.string("uuid") : item.string("id")
        let rawText = item.string("message").isEmpty ? item.string("body") : item.string("message")
        let time = item.string("created_at_human").isEmpty ? (item.string("created_at").isEmpty ? item.string("time") : item.string("created_at")) : item.string("created_at_human")
        let reaction = item.string("reaction")
        let isEdited = item.bool("is_edited") || item.bool("edited") || !item.string("edited_at").isEmpty
        let statusLower = item.string("status").lowercased()
        let isFailed = statusLower == "failed" || item.bool("failed")
        let isRead = item.bool("is_read") || item.bool("seen") || !item.string("read_at").isEmpty || statusLower == "read" || statusLower == "seen"
        let isDelivered = isRead || item.bool("is_delivered") || !item.string("delivered_at").isEmpty || statusLower == "delivered"

        let replyObj = item.json("reply_to").object != nil
            ? item.json("reply_to")
            : (item.json("parent").object != nil ? item.json("parent") : item.json("quoted_message"))
        let structuredQuoteText = replyObj.string("body", default: replyObj.string("message"))
        let structuredQuoteSender = replyObj.string("sender_name", default: replyObj.json("sender").string("name"))

        let lat = item.double("latitude")
        let lng = item.double("longitude")
        let isLocationMessage = item.string("type").lowercased() == "location" || (lat != 0 && lng != 0) || rawText.contains("maps.google.com/?q=")
        let validAttachments = item.jsonArray("attachments").filter { att in
            let t = att.string("type").lowercased()
            return !internalMetaTypes.contains(t)
        }
        let mediaUrl = !item.string("media_url").isEmpty ? item.string("media_url")
            : (!item.string("attachment_url").isEmpty ? item.string("attachment_url")
            : (!item.string("audio_url").isEmpty ? item.string("audio_url")
            : (validAttachments.first?.string("url") ?? "")))
        let lowerMedia = mediaUrl.lowercased()
        let msgType = item.string("type").lowercased()
        let isAudioAttachment = lowerMedia.hasSuffix(".m4a") || lowerMedia.hasSuffix(".mp3")
            || lowerMedia.hasSuffix(".aac") || lowerMedia.hasSuffix(".wav") || lowerMedia.hasSuffix(".ogg")
            || ((msgType == "audio" || msgType == "voice") && !mediaUrl.isEmpty)
        let isVideoAttachment = lowerMedia.hasSuffix(".mp4") || lowerMedia.hasSuffix(".mov") || msgType == "video"
        let isDocAttachment = !isAudioAttachment && (
            lowerMedia.hasSuffix(".pdf") || lowerMedia.hasSuffix(".doc") || lowerMedia.hasSuffix(".docx")
            || lowerMedia.hasSuffix(".xls") || lowerMedia.hasSuffix(".xlsx") || lowerMedia.hasSuffix(".csv")
            || lowerMedia.hasSuffix(".txt") || lowerMedia.hasSuffix(".zip")
            || msgType == "file" || msgType == "document"
        )
        let isViewOnce = item.bool("is_view_once")
            || item.bool("view_once")
            || item.bool("view_once_opened")
            || validAttachments.contains(where: { $0.bool("is_view_once") || $0.bool("view_once") })
            || rawText.contains("🔒 View-Once")
        let isViewOnceOpened = item.bool("view_once_opened")
            || item.bool("is_opened")
            || openedViewOnceIds.contains(msgId)
            || (isViewOnce && mediaUrl.isEmpty && !isMine)
        let isStructuredBooking = rawText.contains("*BOOKING CONFIRMED*") || (rawText.contains("Order #") && rawText.contains("Service:"))
        let metaObj = item.json("meta")
        let isPollMessage = msgType == "poll"
            || metaObj.string("type").lowercased() == "poll"
            || !metaObj.array("options").isEmpty
            || item.json("poll").object != nil
            || rawText.hasPrefix("📊 Poll:")

        HStack {
            if isMine { Spacer(minLength: 52) }
            VStack(alignment: isMine ? .trailing : .leading, spacing: 4) {
                if !isMine && showGroupSenderDM {
                    let sId = item.int("sender_id", default: item.json("sender").int("id"))
                    let sPhone = item.string("sender_phone", default: item.json("sender").string("phone"))
                    let sName = item.string("sender_name", default: item.json("sender").string("name", default: "Member"))
                    if (sId > 0 || !sPhone.isEmpty) && sId != SessionStore.shared.userId {
                        Button {
                            onTapSenderToDM?(sId, sPhone, sName)
                        } label: {
                            HStack(spacing: 4) {
                                Text(sName)
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(LipslayPalette.navBlue)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(LipslayPalette.navBlue)
                            }
                            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isOpeningDirectChat)
                        .accessibilityLabel("Message \(sName) directly")
                    }
                }
                if isViewOnce {
                    viewOnceBubble(
                        msgId: msgId,
                        mediaUrl: mediaUrl,
                        isVideo: isVideoAttachment,
                        isOpened: isViewOnceOpened
                    )
                } else if isAudioAttachment {
                    ChatVoiceNoteBubbleView(
                        audioUrl: mediaUrl,
                        durationSeconds: item.int("duration"),
                        isMine: isMine
                    )
                } else if !mediaUrl.isEmpty && isDocAttachment {
                    // LOCK-151 Document Attachment Card
                    let docName = URL(string: mediaUrl)?.lastPathComponent ?? (rawText.isEmpty ? "Document.pdf" : rawText)
                    let ext = (docName.components(separatedBy: ".").last ?? "FILE").uppercased()
                    Link(destination: URL(string: MediaURL.resolve(mediaUrl)) ?? URL(string: "https://lipslay.ae")!) {
                        HStack(spacing: 10) {
                            Text(ext)
                                .font(.system(size: 11, weight: .heavy))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 10)
                                .background(LipslayPalette.coral)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(docName)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(LipslayPalette.ink)
                                    .lineLimit(1)
                                Text("Tap to open / download")
                                    .font(.system(size: 10))
                                    .foregroundColor(LipslayPalette.mute)
                            }
                            Spacer()
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 18))
                                .foregroundColor(LipslayPalette.coral)
                        }
                        .padding(10)
                        .frame(maxWidth: 260)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                } else if !mediaUrl.isEmpty {
                    Button {
                        onOpenMedia?(mediaUrl, rawText)
                    } label: {
                        LipslayAsyncImage(path: mediaUrl)
                            .frame(maxWidth: 220, maxHeight: 220)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                if isPollMessage {
                    CustomerChatPollCard(item: item, isMine: isMine, onVoted: onPollVoted)
                } else if isLocationMessage {
                    let mapUrl = (lat != 0 && lng != 0)
                        ? URL(string: String(format: "https://maps.apple.com/?ll=%.6f,%.6f&q=Shared+Location", lat, lng))
                        : URL(string: rawText.components(separatedBy: .whitespacesAndNewlines).first(where: { $0.hasPrefix("http") }) ?? "https://maps.apple.com")
                    Link(destination: mapUrl ?? URL(string: "https://lipslay.ae")!) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Image(systemName: "location.circle.fill")
                                    .font(.title3)
                                    .foregroundColor(isMine ? .white : LipslayPalette.emerald)
                                Text("Shared Live Location")
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundColor(isMine ? .white : LipslayPalette.ink)
                            }
                            Text("Tap to open turn-by-turn directions in Maps")
                                .font(.caption2)
                                .foregroundColor(isMine ? .white.opacity(0.86) : LipslayPalette.mute)
                        }
                        .padding(12)
                        .frame(maxWidth: 250, alignment: .leading)
                        .background(isMine ? LipslayPalette.coral : LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                } else if isStructuredBooking {
                    // LOCK-143 StructuredBookingCardMessage Bubble
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Image(systemName: "calendar.badge.checkmark")
                                .foregroundColor(LipslayPalette.coral)
                            Text("BOOKING CONFIRMED")
                                .font(.system(size: 11, weight: .heavy))
                                .foregroundColor(LipslayPalette.coral)
                            Spacer()
                        }
                        Divider()
                        Text(rawText.replacingOccurrences(of: "*BOOKING CONFIRMED*", with: "").trimmingCharacters(in: .whitespacesAndNewlines))
                            .font(.bodySmall)
                            .foregroundColor(LipslayPalette.ink)
                            .lineSpacing(3)
                    }
                    .padding(14)
                    .frame(maxWidth: 270, alignment: .leading)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(LipslayPalette.coral.opacity(0.4), lineWidth: 1)
                    )
                } else if !structuredQuoteText.isEmpty || rawText.hasPrefix("[Status Reply]:") {
                    let quote: String = !structuredQuoteText.isEmpty
                        ? structuredQuoteText
                        : (rawText.components(separatedBy: "\n").first?.replacingOccurrences(of: "[Status Reply]:", with: "").trimmingCharacters(in: .whitespaces) ?? "")
                    let replyBody: String = !structuredQuoteText.isEmpty
                        ? rawText
                        : rawText.components(separatedBy: "\n").dropFirst().joined(separator: "\n")
                    VStack(alignment: .leading, spacing: 6) {
                        VStack(alignment: .leading, spacing: 2) {
                            if !structuredQuoteSender.isEmpty {
                                Text(structuredQuoteSender)
                                    .font(.system(size: 10, weight: .heavy))
                                    .opacity(0.9)
                            }
                            Text(quote)
                                .font(.labelSmall)
                                .lineLimit(2)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.black.opacity(0.16))
                        .clipShape(RoundedRectangle(cornerRadius: 8))

                        Text(replyBody)
                            .font(.bodyMedium)
                    }
                    .foregroundColor(isMine ? .white : LipslayPalette.ink)
                    .frame(maxWidth: 260, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(isMine ? LipslayPalette.coral : LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                } else if !rawText.isEmpty && !isDocAttachment && !isAudioAttachment && !isViewOnce && !isPollMessage {
                    Text(rawText)
                        .font(.bodyMedium)
                        .foregroundColor(isMine ? .white : LipslayPalette.ink)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(isMine ? LipslayPalette.coral : LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }

                HStack(spacing: 4) {
                    if isStarred {
                        Image(systemName: "star.fill")
                            .font(.system(size: 9))
                            .foregroundColor(LipslayPalette.starGold)
                    }
                    if !reaction.isEmpty {
                        Text(reaction).font(.caption)
                    }
                    if isEdited {
                        Text("edited •")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(LipslayPalette.subtle)
                    }
                    if !time.isEmpty {
                        Text(time.count > 16 ? String(time.suffix(8)) : time)
                            .font(.system(size: 10))
                            .foregroundColor(LipslayPalette.subtle)
                    }
                    if isMine {
                        if isFailed {
                            Button {
                                onRetryFailed?(item)
                            } label: {
                                Text("⚠️ FAILED • Retry")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(LipslayPalette.danger)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Message failed to send. Tap to retry.")
                        } else if statusLower == "sending" {
                            Text("⏳")
                                .font(.system(size: 10))
                                .foregroundColor(LipslayPalette.subtle)
                                .accessibilityLabel("Sending message")
                        } else {
                            // 3-Stage Ticks: ✓ (sent) | grey ✓✓ (delivered) | sky-blue ✓✓ (read)
                            Text(isDelivered ? "✓✓" : "✓")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(isRead ? Color(hex: 0x0284C7) : LipslayPalette.subtle)
                        }
                    }
                }
            }
            .contextMenu {
                ForEach(["❤️", "👍", "😂", "😮", "😢", "🙏"], id: \.self) { emoji in
                    Button("React \(emoji)") { onReact?(emoji) }
                }
                Divider()
                Button {
                    onReply?(rawText)
                } label: {
                    Label("Reply", systemImage: "arrowshape.turn.up.left")
                }
                Button {
                    onStar?(rawText)
                } label: {
                    Label(isStarred ? "Unstar Message" : "Star Message", systemImage: isStarred ? "star.slash" : "star.fill")
                }
                Button {
                    onForward?(rawText)
                } label: {
                    Label("Forward", systemImage: "arrowshape.turn.up.right")
                }
                Button {
                    onPin?(rawText)
                } label: {
                    Label("Pin Message", systemImage: "pin")
                }
                Button {
                    UIPasteboard.general.string = rawText
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                if isMine && canEdit {
                    Button {
                        onEdit?(rawText)
                    } label: {
                        Label("Edit Message (15m)", systemImage: "pencil")
                    }
                }
                Button(role: .destructive) {
                    onDeleteForMe?()
                } label: {
                    Label("Delete for Me", systemImage: "eye.slash")
                }
                if isMine {
                    Button(role: .destructive) {
                        onDelete?()
                    } label: {
                        Label("Delete for Everyone", systemImage: "trash")
                    }
                }
            }
            if !isMine { Spacer(minLength: 52) }
        }
    }

    @ViewBuilder
    private func viewOnceBubble(msgId: String, mediaUrl: String, isVideo: Bool, isOpened: Bool) -> some View {
        if isOpened {
            HStack(spacing: 8) {
                Image(systemName: "circle.dashed")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(isMine ? .white.opacity(0.75) : LipslayPalette.mute)
                Text("Opened")
                    .font(.system(size: 13.5, weight: .semibold).italic())
                    .foregroundColor(isMine ? .white.opacity(0.85) : LipslayPalette.mute)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(isMine ? LipslayPalette.coral.opacity(0.65) : LipslayPalette.surface2)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        } else if isMine {
            HStack(spacing: 8) {
                Image(systemName: "1.circle.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                Text(isVideo ? "View-once video sent" : "View-once photo sent")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(.white)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(LipslayPalette.coral)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        } else {
            Button {
                guard !mediaUrl.isEmpty else { return }
                onOpenViewOnce?(msgId, mediaUrl, isVideo)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "1.circle.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(LipslayPalette.coral)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(isVideo ? "Video" : "Photo")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundColor(LipslayPalette.ink)
                        Text("Tap to view once")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(LipslayPalette.coral)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(LipslayPalette.surface2)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(LipslayPalette.coral.opacity(0.45), lineWidth: 1.2)
                )
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - LOCK-151 Multi-Chat Forward Message Picker Sheet (Up to 5 Chats)
struct CustomerForwardMessagePickerSheet: View {
    let messageText: String
    let onComplete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var conversations: [LipslayJSON] = []
    @State private var selectedKeys: Set<String> = []
    @State private var isLoading = true
    @State private var isSending = false
    private let api = AppEnvironment.shared.api

    private func convKey(_ conv: LipslayJSON, idx: Int) -> String {
        let u = conv.string("uuid")
        if !u.isEmpty { return u }
        let cid = conv.int("id")
        return cid > 0 ? "id_\(cid)" : "idx_\(idx)"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                List {
                    ForEach(Array(conversations.enumerated()), id: \.offset) { idx, conv in
                        let key = convKey(conv, idx: idx)
                        let selected = selectedKeys.contains(key)
                        let name = conv.json("peer").string("name").isEmpty ? conv.string("name", default: "Lipslay Chat") : conv.json("peer").string("name")
                        Button {
                            if selected {
                                selectedKeys.remove(key)
                            } else if selectedKeys.count < 5 {
                                selectedKeys.insert(key)
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(selected ? LipslayPalette.coral : LipslayPalette.mute)
                                LipslayAsyncImage(path: conv.json("peer").string("avatar"))
                                    .frame(width: 40, height: 40)
                                    .clipShape(Circle())
                                Text(name)
                                    .font(.bodyLarge)
                                    .foregroundColor(LipslayPalette.ink)
                                Spacer()
                            }
                        }
                    }
                }

                if !selectedKeys.isEmpty {
                    Button {
                        forwardSelected()
                    } label: {
                        Text(isSending ? "Forwarding…" : "Forward to \(selectedKeys.count) Chat\(selectedKeys.count == 1 ? "" : "s") (Max 5)")
                            .font(.titleSmall)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(LipslayPalette.coral)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .disabled(isSending)
                    .padding(16)
                    .background(LipslayPalette.pageBg)
                }
            }
            .navigationTitle("Forward Message (Max 5)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                if let obj = try? await api.get("/v1/chat/conversations") {
                    conversations = obj.jsonArray("data").isEmpty ? obj.jsonArray("conversations") : obj.jsonArray("data")
                }
                isLoading = false
            }
        }
    }

    private func forwardSelected() {
        isSending = true
        let body = "↪️ Forwarded:\n\(messageText)"
        let targets = conversations.enumerated().compactMap { idx, conv -> LipslayJSON? in
            selectedKeys.contains(convKey(conv, idx: idx)) ? conv : nil
        }
        Task {
            // v1.4.97 parity: prefer server-side batch forward endpoint when target UUIDs exist
            let targetUuids = targets.map { $0.string("uuid") }.filter { !$0.isEmpty }
            if !targetUuids.isEmpty,
               let firstUuid = targetUuids.first,
               (try? await api.post("/messenger/conversations/\(firstUuid)/forward", [
                   "message_text": body,
                   "target_conversation_uuids": targetUuids
               ])) != nil {
                await MainActor.run {
                    isSending = false
                    onComplete()
                    dismiss()
                }
                return
            }
            for conv in targets {
                let cid = conv.int("id")
                let cuuid = conv.string("uuid")
                if cid > 0 {
                    _ = try? await api.post("/v1/chat/conversations/\(cid)/messages", [
                        "message": body, "body": body, "type": "text", "is_forwarded": true
                    ])
                } else if !cuuid.isEmpty {
                    _ = try? await api.post("/messenger/conversations/\(cuuid)/messages", [
                        "message": body, "body": body, "type": "text", "is_forwarded": true
                    ])
                }
            }
            await MainActor.run {
                isSending = false
                onComplete()
                dismiss()
            }
        }
    }
}

// MARK: - 3-Tab `Media | Docs | Links` Sheet (`v1.4.89` #4 Parity)

struct CustomerThreadMediaDocsLinksSheet: View {
    var convId: Int = 0
    let messages: [LipslayJSON]
    let peerName: String
    let onOpenMedia: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab = 0 // 0 = Media, 1 = Docs, 2 = Links
    @State private var serverMedia: [LipslayJSON] = []
    @State private var serverDocs: [LipslayJSON] = []
    @State private var serverLinks: [String] = []

    private var mediaItems: [(url: String, isVideo: Bool, title: String)] {
        messages.compactMap { m in
            let url = [m.string("media_url"), m.string("attachment_url"), m.jsonArray("attachments").first?.string("url") ?? ""]
                .first(where: { !$0.isEmpty }) ?? ""
            guard !url.isEmpty else { return nil }
            let lower = url.lowercased()
            let t = m.string("type").lowercased()
            let isAudio = lower.hasSuffix(".m4a") || lower.hasSuffix(".mp3") || lower.hasSuffix(".aac") || lower.hasSuffix(".wav") || t == "audio" || t == "voice"
            let isDoc = lower.hasSuffix(".pdf") || lower.hasSuffix(".doc") || lower.hasSuffix(".docx") || lower.hasSuffix(".xls") || lower.hasSuffix(".xlsx") || lower.hasSuffix(".csv") || lower.hasSuffix(".txt") || lower.hasSuffix(".zip") || t == "file" || t == "document"
            guard !isAudio && !isDoc else { return nil }
            let isVid = lower.hasSuffix(".mp4") || lower.hasSuffix(".mov") || t == "video"
            return (url, isVid, peerName)
        }
    }

    private var docItems: [(url: String, title: String)] {
        messages.compactMap { m in
            let url = [m.string("media_url"), m.string("attachment_url"), m.jsonArray("attachments").first?.string("url") ?? ""]
                .first(where: { !$0.isEmpty }) ?? ""
            guard !url.isEmpty else { return nil }
            let lower = url.lowercased()
            let t = m.string("type").lowercased()
            let isDoc = lower.hasSuffix(".pdf") || lower.hasSuffix(".doc") || lower.hasSuffix(".docx") || lower.hasSuffix(".xls") || lower.hasSuffix(".xlsx") || lower.hasSuffix(".csv") || lower.hasSuffix(".txt") || lower.hasSuffix(".zip") || t == "file" || t == "document"
            guard isDoc else { return nil }
            let label = URL(string: MediaURL.resolve(url))?.lastPathComponent ?? "Document"
            return (url, label)
        }
    }

    private var linkItems: [String] {
        var found: [String] = []
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for m in messages {
            let txt = m.string("message").isEmpty ? m.string("body") : m.string("message")
            guard let detector, !txt.isEmpty else { continue }
            let range = NSRange(txt.startIndex..<txt.endIndex, in: txt)
            for match in detector.matches(in: txt, options: [], range: range) {
                if let r = Range(match.range, in: txt) {
                    let s = String(txt[r])
                    if s.lowercased().hasPrefix("http"), !found.contains(s) {
                        found.append(s)
                    }
                }
            }
        }
        return found
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Picker("Category", selection: $selectedTab) {
                    Text("Media (\(mediaItems.count))").tag(0)
                    Text("Docs (\(docItems.count))").tag(1)
                    Text("Links (\(linkItems.count))").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 8)

                if selectedTab == 0 {
                    if mediaItems.isEmpty {
                        Spacer()
                        LipslayEmptyState(icon: "photo.on.rectangle", title: "No Shared Media", subtitle: "Photos and videos shared in this chat will appear here.")
                        Spacer()
                    } else {
                        ScrollView {
                            let cols = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]
                            LazyVGrid(columns: cols, spacing: 6) {
                                ForEach(Array(mediaItems.enumerated()), id: \.offset) { _, item in
                                    Button {
                                        onOpenMedia(item.url, item.title)
                                    } label: {
                                        ZStack {
                                            LipslayAsyncImage(path: item.url)
                                                .frame(height: 112)
                                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                            if item.isVideo {
                                                Image(systemName: "play.circle.fill")
                                                    .font(.title2)
                                                    .foregroundColor(.white)
                                                    .shadow(radius: 4)
                                            }
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                } else if selectedTab == 1 {
                    if docItems.isEmpty {
                        Spacer()
                        LipslayEmptyState(icon: "doc.text", title: "No Documents", subtitle: "PDFs and files shared in this chat will appear here.")
                        Spacer()
                    } else {
                        List {
                            ForEach(Array(docItems.enumerated()), id: \.offset) { _, doc in
                                Button {
                                    if let u = URL(string: MediaURL.resolve(doc.url)) {
                                        UIApplication.shared.open(u)
                                    }
                                } label: {
                                    Label(doc.title, systemImage: "doc.fill")
                                        .foregroundColor(LipslayPalette.ink)
                                }
                            }
                        }
                        .listStyle(.plain)
                    }
                } else {
                    if linkItems.isEmpty {
                        Spacer()
                        LipslayEmptyState(icon: "link", title: "No Links", subtitle: "Shared web links in this chat will appear here.")
                        Spacer()
                    } else {
                        List {
                            ForEach(linkItems, id: \.self) { link in
                                Button {
                                    if let u = URL(string: link) {
                                        UIApplication.shared.open(u)
                                    }
                                } label: {
                                    Label(link, systemImage: "safari")
                                        .font(.caption)
                                        .foregroundColor(LipslayPalette.navBlue)
                                        .lineLimit(2)
                                }
                            }
                        }
                        .listStyle(.plain)
                    }
                }
            }
            .navigationTitle("Media, Links & Docs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: - LOCK-151 Unified Social & Contact Profile Sheet (`GET /v1/chat/social-profile/{id}`)
struct CustomerContactProfileSheet: View {
    let userId: Int
    let fallbackName: String
    let fallbackAvatar: String
    var onOpenLightbox: ((String, String) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var profile: LipslayJSON = LipslayJSON([:])
    @State private var isFollowing = false
    @State private var followersCount = 0
    @State private var followingCount = 0
    @State private var totalLikesCount = 0
    @State private var selectedTab = 0 // 0 = Reels, 1 = Photos
    @State private var reels: [LipslayJSON] = []
    @State private var photos: [String] = []
    private let api = AppEnvironment.shared.api

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Button {
                        if !fallbackAvatar.isEmpty {
                            dismiss()
                            onOpenLightbox?(fallbackAvatar, fallbackName)
                        }
                    } label: {
                        LipslayAsyncImage(path: profile.string("avatar").isEmpty ? fallbackAvatar : profile.string("avatar"))
                            .frame(width: 88, height: 88)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(LipslayPalette.coral, lineWidth: 2))
                    }
                    .buttonStyle(.plain)

                    VStack(spacing: 4) {
                        Text(profile.string("name").isEmpty ? fallbackName : profile.string("name"))
                            .font(.headlineSmall)
                            .foregroundColor(LipslayPalette.ink)
                        let handle = profile.string("username", default: fallbackName.lowercased().replacingOccurrences(of: " ", with: ""))
                        Text("🔗 lipslay.ae/\(handle)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(LipslayPalette.coral)
                    }

                    // 4-Column Social Stats Bar: Posts & Reels | Followers | Following | Likes
                    HStack(spacing: 0) {
                        statCol(value: "\(reels.count + photos.count)", label: "Posts & Reels")
                        statCol(value: "\(followersCount)", label: "Followers")
                        statCol(value: "\(followingCount)", label: "Following")
                        statCol(value: "\(totalLikesCount)", label: "Likes")
                    }
                    .padding(.vertical, 10)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    // + Follow / ✓ Following Toggle (`POST /v1/users/{id}/follow`)
                    Button {
                        toggleFollow()
                    } label: {
                        Text(isFollowing ? "✓ Following" : "+ Follow")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(isFollowing ? LipslayPalette.ink : .white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(isFollowing ? LipslayPalette.surface2 : LipslayPalette.coral)
                            .clipShape(Capsule())
                    }

                    Picker("Media", selection: $selectedTab) {
                        Text("🎬 Reels (\(reels.count))").tag(0)
                        Text("🖼️ Photos (\(photos.count))").tag(1)
                    }
                    .pickerStyle(.segmented)

                    let cols = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
                    if selectedTab == 0 {
                        LazyVGrid(columns: cols, spacing: 8) {
                            ForEach(Array(reels.enumerated()), id: \.offset) { _, r in
                                let thumb = r.string("thumbnail_url").isEmpty ? r.string("video_url") : r.string("thumbnail_url")
                                Button {
                                    onOpenLightbox?(thumb, r.string("caption", default: fallbackName))
                                    dismiss()
                                } label: {
                                    LipslayAsyncImage(path: thumb)
                                        .frame(height: 130)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } else {
                        LazyVGrid(columns: cols, spacing: 8) {
                            ForEach(photos, id: \.self) { url in
                                Button {
                                    onOpenLightbox?(url, fallbackName)
                                    dismiss()
                                } label: {
                                    LipslayAsyncImage(path: url)
                                        .frame(height: 110)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle("Contact Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                await loadSocialProfile()
            }
        }
    }

    private func statCol(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 15, weight: .heavy))
                .foregroundColor(LipslayPalette.ink)
            Text(label)
                .font(.system(size: 10))
                .foregroundColor(LipslayPalette.mute)
        }
        .frame(maxWidth: .infinity)
    }

    private func loadSocialProfile() async {
        guard userId > 0 else { return }
        if let res = try? await api.get("/v1/chat/social-profile/\(userId)") {
            let d = res.json("data").raw == nil ? res : res.json("data")
            profile = d
            isFollowing = d.bool("is_following")
            followersCount = d.int("followers_count")
            followingCount = d.int("following_count")
            totalLikesCount = d.int("likes_count")
            reels = d.jsonArray("reels")
            photos = d.jsonArray("photos").map { $0.string("url").isEmpty ? ($0.string ?? "") : $0.string("url") }.filter { !$0.isEmpty }
        }
    }

    private func toggleFollow() {
        isFollowing.toggle()
        followersCount = max(0, followersCount + (isFollowing ? 1 : -1))
        guard userId > 0 else { return }
        Task {
            _ = try? await api.post("/v1/users/\(userId)/follow", [:])
        }
    }
}

// MARK: - Real `.m4a` Voice Note Recorder (`AVAudioRecorder` + 16-Bar dB Meter)

@MainActor
final class ChatVoiceRecorderController: NSObject, ObservableObject {
    @Published var levels: [CGFloat] = Array(repeating: 6.0, count: 16)
    @Published var elapsedSeconds: Int = 0

    private var recorder: AVAudioRecorder?
    private var fileURL: URL?
    private var meterTimer: Timer?
    private var accumulatedTicks: Int = 0

    func startRecording() async -> Bool {
        cancelRecording()
        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else { return false }

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
        } catch {
            return false
        }

        let targetURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lipslay_voice_\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]

        do {
            let rec = try AVAudioRecorder(url: targetURL, settings: settings)
            rec.isMeteringEnabled = true
            guard rec.record() else { return false }
            self.recorder = rec
            self.fileURL = targetURL
            self.elapsedSeconds = 0
            self.accumulatedTicks = 0
            self.levels = Array(repeating: 6.0, count: 16)
            startMeterTimer()
            return true
        } catch {
            return false
        }
    }

    func setPaused(_ paused: Bool) {
        guard let recorder else { return }
        if paused {
            recorder.pause()
            stopMeterTimer()
        } else {
            recorder.record()
            startMeterTimer()
        }
    }

    func cancelRecording() {
        stopMeterTimer()
        recorder?.stop()
        recorder = nil
        if let url = fileURL {
            try? FileManager.default.removeItem(at: url)
        }
        fileURL = nil
        elapsedSeconds = 0
        levels = Array(repeating: 6.0, count: 16)
    }

    func finishRecording() -> (data: Data, duration: Int)? {
        stopMeterTimer()
        recorder?.stop()
        recorder = nil
        let dur = max(1, elapsedSeconds)
        elapsedSeconds = 0
        levels = Array(repeating: 6.0, count: 16)
        guard let url = fileURL, let data = try? Data(contentsOf: url) else {
            return nil
        }
        try? FileManager.default.removeItem(at: url)
        fileURL = nil
        return (data, dur)
    }

    private func startMeterTimer() {
        stopMeterTimer()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let rec = self.recorder, rec.isRecording else { return }
                rec.updateMeters()
                let power = rec.averagePower(forChannel: 0) // -160 .. 0 dB
                let normalized = max(0.0, min(1.0, (Double(power) + 50.0) / 50.0))
                let barHeight = CGFloat(5.0 + normalized * 18.0)
                var next = Array(self.levels.dropFirst())
                next.append(barHeight)
                self.levels = next

                self.accumulatedTicks += 1
                if self.accumulatedTicks % 10 == 0 {
                    self.elapsedSeconds += 1
                }
            }
        }
    }

    private func stopMeterTimer() {
        meterTimer?.invalidate()
        meterTimer = nil
    }
}

// MARK: - Inline `AVPlayer` Voice-Note Playback Bubble (`1x / 1.5x / 2x` Speed + Proximity Earpiece + `https://lipslay.ae/` Relative URL Resolution)

struct ChatVoiceNoteBubbleView: View {
    let audioUrl: String
    let durationSeconds: Int
    let isMine: Bool

    @StateObject private var playerVM = VoiceBubblePlayerModel()

    var body: some View {
        let totalSecs = playerVM.resolvedDuration > 0 ? playerVM.resolvedDuration : max(1, durationSeconds)
        let displaySecs = playerVM.isPlaying ? playerVM.currentSeconds : totalSecs

        HStack(spacing: 8) {
            Button {
                playerVM.toggle(rawUrl: audioUrl)
            } label: {
                Image(systemName: playerVM.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(isMine ? LipslayPalette.coral : .white)
                    .frame(width: 34, height: 34)
                    .background(isMine ? Color.white : LipslayPalette.coral)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 2.5) {
                ForEach(0..<18, id: \.self) { idx in
                    let frac = Double(idx) / 18.0
                    let active = frac <= playerVM.progress
                    let sampleH = CGFloat(6 + ((idx * 11 + 5) % 14))
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(
                            isMine
                                ? (active ? Color.white : Color.white.opacity(0.4))
                                : (active ? LipslayPalette.coral : LipslayPalette.mute.opacity(0.35))
                        )
                        .frame(width: 2.5, height: sampleH)
                }
            }
            .frame(height: 22)

            Text(String(format: "%d:%02d", displaySecs / 60, displaySecs % 60))
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundColor(isMine ? .white.opacity(0.92) : LipslayPalette.mute)

            Button {
                playerVM.cyclePlaybackSpeed()
            } label: {
                Text(playerVM.speedLabel)
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundColor(isMine ? LipslayPalette.coral : .white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(isMine ? Color.white.opacity(0.92) : LipslayPalette.coral)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(isMine ? LipslayPalette.coral : LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onDisappear {
            playerVM.stop()
        }
    }
}

@MainActor
private final class VoiceBubblePlayerModel: ObservableObject {
    @Published var isPlaying = false
    @Published var progress: Double = 0
    @Published var currentSeconds: Int = 0
    @Published var resolvedDuration: Int = 0
    @Published var playbackRate: Float = 1.0

    private var player: AVPlayer?
    private var activeUrlString: String = ""
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var proximityObserver: NSObjectProtocol?
    private var stopVoicePlaybackObserver: NSObjectProtocol?

    init() {
        stopVoicePlaybackObserver = NotificationCenter.default.addObserver(
            forName: .lipslayStopVoiceNotePlayback,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stop()
            }
        }
    }

    deinit {
        if let stopVoicePlaybackObserver {
            NotificationCenter.default.removeObserver(stopVoicePlaybackObserver)
        }
    }

    var speedLabel: String {
        if abs(playbackRate - 1.5) < 0.05 { return "1.5x" }
        if abs(playbackRate - 2.0) < 0.05 { return "2x" }
        return "1x"
    }

    func cyclePlaybackSpeed() {
        if abs(playbackRate - 1.0) < 0.05 {
            playbackRate = 1.5
        } else if abs(playbackRate - 1.5) < 0.05 {
            playbackRate = 2.0
        } else {
            playbackRate = 1.0
        }
        if isPlaying {
            player?.rate = playbackRate
        }
    }

    func toggle(rawUrl: String) {
        if isPlaying && activeUrlString == rawUrl {
            player?.pause()
            isPlaying = false
            disableProximityMonitoring()
            return
        }

        if let player, activeUrlString == rawUrl {
            configureAudioForProximity()
            enableProximityMonitoring()
            player.playImmediately(atRate: playbackRate)
            isPlaying = true
            return
        }

        if !activeUrlString.isEmpty && activeUrlString != rawUrl {
            stop()
        }

        // Always resolve relative audio URLs against `https://lipslay.ae/`
        guard let url = MediaURL.resolveURL(rawUrl) else { return }
        activeUrlString = rawUrl
        configureAudioForProximity()
        enableProximityMonitoring()

        let item = AVPlayerItem(url: url)
        item.audioTimePitchAlgorithm = .timeDomain
        let av = AVPlayer(playerItem: item)
        self.player = av

        let interval = CMTime(seconds: 0.15, preferredTimescale: 600)
        timeObserver = av.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, self.activeUrlString == rawUrl, self.player === av else { return }
                let secs = max(0, time.seconds.isFinite ? time.seconds : 0)
                self.currentSeconds = Int(secs)
                if let dur = av.currentItem?.duration.seconds, dur.isFinite && dur > 0 {
                    self.resolvedDuration = max(1, Int(dur.rounded()))
                    self.progress = min(1.0, max(0.0, secs / dur))
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.activeUrlString == rawUrl, self.player === av else { return }
                self.isPlaying = false
                self.progress = 0
                self.currentSeconds = 0
                self.player?.seek(to: .zero)
                self.disableProximityMonitoring()
            }
        }

        av.playImmediately(atRate: playbackRate)
        isPlaying = true
    }

    private func enableProximityMonitoring() {
        guard CallCenter.shared.activeSession == nil && CallCenter.shared.incomingSession == nil else {
            disableProximityMonitoring()
            return
        }
        UIDevice.current.isProximityMonitoringEnabled = true
        guard proximityObserver == nil else { return }
        proximityObserver = NotificationCenter.default.addObserver(
            forName: UIDevice.proximityStateDidChangeNotification,
            object: UIDevice.current,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.configureAudioForProximity()
            }
        }
    }

    private func disableProximityMonitoring() {
        if let proximityObserver {
            NotificationCenter.default.removeObserver(proximityObserver)
        }
        proximityObserver = nil
        if CallCenter.shared.activeSession == nil && CallCenter.shared.incomingSession == nil {
            UIDevice.current.isProximityMonitoringEnabled = false
        }
    }

    private func configureAudioForProximity() {
        guard CallCenter.shared.activeSession == nil && CallCenter.shared.incomingSession == nil else {
            disableProximityMonitoring()
            return
        }
        let session = AVAudioSession.sharedInstance()
        if UIDevice.current.proximityState {
            // Held to ear -> route privately through earpiece
            try? session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP])
            try? session.overrideOutputAudioPort(.none)
            try? session.setActive(true)
        } else {
            // Away from ear -> loudspeaker playback
            try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try? session.setActive(true)
        }
    }

    func stop() {
        player?.pause()
        isPlaying = false
        activeUrlString = ""
        disableProximityMonitoring()
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        player = nil
    }
}

// MARK: - `.mov` -> 720p `.mp4` Hardware H.264 Compressor (`AVAssetExportSession`)

enum ChatVideoCompressor {
    static func compressTo720pMP4(data: Data, inputExt: String = "mov") async -> Data? {
        let inURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lipslay_in_\(UUID().uuidString).\(inputExt)")
        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("lipslay_out_\(UUID().uuidString).mp4")
        defer {
            try? FileManager.default.removeItem(at: inURL)
            try? FileManager.default.removeItem(at: outURL)
        }

        guard (try? data.write(to: inURL)) != nil else { return nil }
        let asset = AVURLAsset(url: inURL)
        let preset = AVAssetExportSession.exportPresets(compatibleWith: asset)
            .contains(AVAssetExportPreset1280x720)
            ? AVAssetExportPreset1280x720
            : AVAssetExportPresetMediumQuality
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            return nil
        }
        session.outputURL = outURL
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously {
                cont.resume()
            }
        }

        guard session.status == .completed,
              let compressed = try? Data(contentsOf: outURL),
              !compressed.isEmpty else {
            return nil
        }
        return compressed
    }
}

// MARK: - Live Location Share Sheet & Group Admin Settings Sheet

struct ChatShareLocationSheet: View {
    let onSendLocation: (Double, Double, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var locationService = LocationService.shared
    @State private var position: MapCameraPosition = .region(
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 25.2048, longitude: 55.2708),
            span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
        )
    )
    @State private var chosenLat: Double = 25.2048
    @State private var chosenLng: Double = 55.2708
    @State private var noteLabel: String = "Doorstep Service Pin"

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Map(position: $position) {
                    Marker(noteLabel, coordinate: CLLocationCoordinate2D(latitude: chosenLat, longitude: chosenLng))
                        .tint(LipslayPalette.coral)
                }
                .onMapCameraChange { ctx in
                    chosenLat = ctx.region.center.latitude
                    chosenLng = ctx.region.center.longitude
                }
                .frame(height: 250)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                Button {
                    locationService.request()
                    if let coord = locationService.coordinate {
                        chosenLat = coord.lat
                        chosenLng = coord.lng
                        position = .region(
                            MKCoordinateRegion(
                                center: CLLocationCoordinate2D(latitude: coord.lat, longitude: coord.lng),
                                span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
                            )
                        )
                    }
                } label: {
                    Label("Use My Live GPS Location", systemImage: "location.fill")
                        .font(.caption.weight(.bold))
                        .foregroundColor(LipslayPalette.emerald)
                }

                TextField("Location Label (e.g. Marina Gate Tower 1, Apt 1402)", text: $noteLabel)
                    .padding(12)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                LipslayPrimaryButton(title: "Share Location Pin", icon: "paperplane.fill") {
                    onSendLocation(chosenLat, chosenLng, noteLabel)
                    dismiss()
                }
            }
            .padding(18)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Share Location")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                locationService.request()
                if let coord = locationService.coordinate {
                    chosenLat = coord.lat
                    chosenLng = coord.lng
                    position = .region(
                        MKCoordinateRegion(
                            center: CLLocationCoordinate2D(latitude: coord.lat, longitude: coord.lng),
                            span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
                        )
                    )
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct CustomerGroupAdminSettingsSheet: View {
    let conversation: LipslayJSON
    let groupUuid: String
    @Environment(\.dismiss) private var dismiss

    @State private var groupName: String = ""
    @State private var groupDescription: String = ""
    @State private var adminOnlyMessages: Bool = false
    @State private var members: [LipslayJSON] = []
    @State private var hideMemberContacts: Bool = true
    @State private var conversationId: Int = 0
    @State private var joinRequests: [LipslayJSON] = []
    @State private var inviteLinkPreview: String = ""
    @State private var isSaving = false
    @State private var isOpeningMemberDm = false
    @State private var memberDmItem: MemberDmTarget? = nil
    @State private var statusBanner: String?

    private struct MemberDmTarget: Identifiable {
        let id: String
        let conversation: LipslayJSON
    }

    private let api = AppEnvironment.shared.api

    var body: some View {
        NavigationStack {
            Form {
                Section("Group Info & Admin Controls") {
                    TextField("Group Name", text: $groupName)
                    TextField("Group Description", text: $groupDescription)
                    Toggle("Only Admins Can Send Messages", isOn: $adminOnlyMessages)
                        .tint(LipslayPalette.coral)

                    Button {
                        Task { await saveGroupSettings() }
                    } label: {
                        Text(isSaving ? "Saving…" : "Save Group Settings")
                            .fontWeight(.bold)
                            .foregroundColor(LipslayPalette.coral)
                    }
                    .disabled(isSaving)
                }

                if let banner = statusBanner {
                    Section {
                        Text(banner)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(LipslayPalette.emerald)
                    }
                }

                Section("Members (\(members.count))") {
                    ForEach(Array(members.enumerated()), id: \.offset) { _, m in
                        let mid = m.int("id", default: m.int("user_id"))
                        let isAdmin = m.bool("is_admin") || m.string("role").lowercased() == "admin"
                        HStack {
                            LipslayAsyncImage(path: m.string("avatar"))
                                .frame(width: 34, height: 34)
                                .clipShape(Circle())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.string("name", default: "Member"))
                                    .font(.bodyMedium.weight(.medium))
                                let memberPhone = m.string("phone", default: m.string("mobile"))
                                if !hideMemberContacts && !memberPhone.isEmpty {
                                    Text(memberPhone)
                                        .font(.caption2)
                                        .foregroundColor(LipslayPalette.mute)
                                }
                                if isAdmin {
                                    Text("Group Admin")
                                        .font(.caption2.weight(.bold))
                                        .foregroundColor(LipslayPalette.emerald)
                                }
                            }
                            Spacer()
                            if !hideMemberContacts && (mid > 0 || !memberPhone.isEmpty) && mid != SessionStore.shared.userId {
                                Button {
                                    let mName = m.string("name", default: "Member")
                                    Task { await openMemberDirectMessage(memberId: mid, memberPhone: memberPhone, memberName: mName) }
                                } label: {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundColor(LipslayPalette.navBlue)
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(isOpeningMemberDm)
                                .accessibilityLabel("Message \(m.string("name", default: "Member")) directly")
                            }
                            if mid > 0 && mid != SessionStore.shared.userId {
                                Menu {
                                    Button(isAdmin ? "Dismiss as Admin" : "Make Group Admin") {
                                        Task {
                                            _ = try? await api.post("/messenger/groups/\(groupUuid)/admins", ["user_id": mid, "is_admin": !isAdmin])
                                            await loadGroupDetails()
                                        }
                                    }
                                    Button("Remove from Group", role: .destructive) {
                                        Task {
                                            let cid = conversationId > 0
                                                ? conversationId
                                                : conversation.int("id", default: conversation.int("conversation_id"))
                                            if cid > 0 {
                                                _ = try? await api.delete("/v1/chat/conversations/\(cid)/members/\(mid)")
                                            }
                                            await loadGroupDetails()
                                        }
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                        .foregroundColor(LipslayPalette.mute)
                                }
                            }
                        }
                    }
                }

                Section("Join Requests & Invite Link") {
                    if !inviteLinkPreview.isEmpty {
                        Text(inviteLinkPreview)
                            .font(.caption.monospaced())
                            .foregroundColor(LipslayPalette.navBlue)
                            .lineLimit(2)
                    }
                    Button {
                        Task {
                            if let res = try? await api.post("/v1/messenger/groups/\(groupUuid)/reset-invite", [:]) {
                                inviteLinkPreview = res.string("invite_url", default: res.string("invite_code", default: "Invite link reset"))
                                statusBanner = "Group invite link has been reset."
                            } else {
                                statusBanner = "Unable to reset invite link right now."
                            }
                        }
                    } label: {
                        Label("Reset Invite Link", systemImage: "arrow.triangle.2.circlepath")
                            .foregroundColor(LipslayPalette.coral)
                    }

                    if joinRequests.isEmpty {
                        Text("No pending join requests.")
                            .font(.caption)
                            .foregroundColor(LipslayPalette.mute)
                    } else {
                        ForEach(Array(joinRequests.enumerated()), id: \.offset) { _, req in
                            let rid = req.int("id")
                            HStack {
                                Text(req.string("name", default: req.json("user").string("name", default: "Member")))
                                    .font(.bodySmall.weight(.semibold))
                                Spacer()
                                Button("Approve") {
                                    Task {
                                        _ = try? await api.post("/v1/messenger/groups/\(groupUuid)/join-requests/\(rid)/approve", [:])
                                        joinRequests.removeAll { $0.int("id") == rid }
                                    }
                                }
                                .font(.caption.weight(.bold))
                                .foregroundColor(LipslayPalette.emerald)
                                .buttonStyle(.plain)
                                Button("Reject") {
                                    Task {
                                        _ = try? await api.post("/v1/messenger/groups/\(groupUuid)/join-requests/\(rid)/reject", [:])
                                        joinRequests.removeAll { $0.int("id") == rid }
                                    }
                                }
                                .font(.caption.weight(.bold))
                                .foregroundColor(LipslayPalette.danger)
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                Section {
                    Button("Leave Group", role: .destructive) {
                        Task {
                            _ = try? await api.post("/messenger/groups/\(groupUuid)/leave", [:])
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Group Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                conversationId = conversation.int("id", default: conversation.int("conversation_id"))
                groupName = conversation.string("name", default: conversation.string("title", default: "Group"))
                groupDescription = conversation.string("description")
                adminOnlyMessages = conversation.bool("admin_only")
                hideMemberContacts = groupUuid.lowercased().hasPrefix("wa_lead_")
                    ? true
                    : conversation.bool("hide_member_contacts", default: true)
                if let jr = try? await api.get("/v1/messenger/groups/\(groupUuid)/join-requests") {
                    joinRequests = jr.jsonArray("requests").isEmpty ? jr.jsonArray("data") : jr.jsonArray("requests")
                }
                members = conversation.jsonArray("members")
                await loadGroupDetails()
            }
            .sheet(item: $memberDmItem) { item in
                NavigationStack {
                    ChatThreadView(conversation: item.conversation)
                }
            }
        }
    }

    private func openMemberDirectMessage(memberId: Int, memberPhone: String, memberName: String) async {
        guard !isOpeningMemberDm, !hideMemberContacts else { return }
        isOpeningMemberDm = true
        defer { isOpeningMemberDm = false }
        var resolvedPeerId = memberId
        if resolvedPeerId <= 0 && !memberPhone.isEmpty {
            if let lookup = try? await api.post("/v1/messenger/contacts/check-single", [
                "phone": memberPhone,
                "identifier": memberPhone
            ]) {
                let root = lookup.json("data").object != nil ? lookup.json("data") : lookup
                resolvedPeerId = root.json("user").int("id", default: root.json("contact").int("user_id"))
            }
        }
        guard resolvedPeerId > 0 else { return }
        let cid = conversationId > 0 ? conversationId : conversation.int("id", default: conversation.int("conversation_id"))
        var payload: [String: Any] = ["peer_id": resolvedPeerId, "type": "direct"]
        if cid > 0 { payload["source_group_id"] = cid }
        if let res = try? await api.post("/v1/chat/conversations", payload) {
            let root = res.json("data").object != nil ? res.json("data") : res
            let convObj = root.json("conversation").object != nil ? root.json("conversation") : root
            var dict = convObj.object ?? [:]
            if ((dict["name"] as? String) ?? "").isEmpty { dict["name"] = memberName }
            if ((dict["title"] as? String) ?? "").isEmpty { dict["title"] = memberName }
            let dmJson = LipslayJSON(dict)
            memberDmItem = MemberDmTarget(id: dmJson.string("uuid", default: "\(resolvedPeerId)"), conversation: dmJson)
        }
    }

    private func loadGroupDetails() async {
        guard !groupUuid.isEmpty, let res = try? await api.get("/messenger/groups/\(groupUuid)") else { return }
        let g = res.json("group").object != nil ? res.json("group") : (res.json("data").object != nil ? res.json("data") : res)
        let fetchedCid = g.int("id", default: g.int("conversation_id"))
        if fetchedCid > 0 { conversationId = fetchedCid }
        if !g.string("name").isEmpty { groupName = g.string("name") }
        if !g.string("description").isEmpty { groupDescription = g.string("description") }
        adminOnlyMessages = g.bool("admin_only", default: adminOnlyMessages)
        if !groupUuid.lowercased().hasPrefix("wa_lead_") && g.value("hide_member_contacts").raw != nil {
            hideMemberContacts = g.bool("hide_member_contacts")
        }
        let serverMembers = !g.jsonArray("members").isEmpty ? g.jsonArray("members") : g.jsonArray("participants")
        if !serverMembers.isEmpty {
            members = serverMembers
        }
    }

    private func saveGroupSettings() async {
        isSaving = true
        defer { isSaving = false }
        _ = try? await api.post("/messenger/groups/\(groupUuid)/settings", [
            "name": groupName,
            "description": groupDescription,
            "admin_only": adminOnlyMessages
        ])
        statusBanner = "Group settings updated!"
    }
}

// MARK: - View-Once Ephemeral Full-Screen Viewer (`POST /v1/chat/messages/{id}/view-once`)

struct CustomerViewOnceTarget: Identifiable {
    let id = UUID()
    let messageId: String
    let mediaUrl: String
    let isVideo: Bool
}

struct CustomerViewOnceViewerSheet: View {
    let target: CustomerViewOnceTarget
    let onMarkedOpened: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var remainingSeconds = 10
    @State private var player: AVPlayer?
    private let countdown = Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if target.isVideo, let player {
                VideoPlayer(player: player)
                    .ignoresSafeArea()
            } else {
                LipslayAsyncImage(path: target.mediaUrl, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            VStack {
                HStack {
                    HStack(spacing: 6) {
                        Image(systemName: "1.circle.fill")
                            .foregroundColor(LipslayPalette.coral)
                        Text("View Once • Auto-closes in \(remainingSeconds)s")
                            .font(.caption.weight(.bold))
                            .foregroundColor(.white)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.black.opacity(0.62))
                    .clipShape(Capsule())

                    Spacer()

                    Button {
                        player?.pause()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundColor(.white)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)

                Spacer()

                Text("🔒 Ephemeral media — disappears permanently when closed")
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.75))
                    .padding(.bottom, 24)
            }
        }
        .onAppear {
            onMarkedOpened(target.messageId)
            if target.isVideo, let url = URL(string: MediaURL.resolve(target.mediaUrl)) {
                let av = AVPlayer(url: url)
                player = av
                av.play()
            }
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
        .onReceive(countdown) { _ in
            if remainingSeconds > 1 {
                remainingSeconds -= 1
            } else {
                player?.pause()
                dismiss()
            }
        }
    }
}
