import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import AVFoundation
import CoreMedia
import UIKit

/// Canonical 1:1 Universal Messenger Thread View — Locked peer header, WebRTC Audio/Video calling (`LOCK-01`/`LOCK-02`/`LOCK-04`), `.m4a` Voice Notes (`AVAudioRecorder` + `AVPlayer` `1x/1.5x/2x`), real Sent/Delivered/Read ticks, photo/offer attachments, and foreground `3.5s` polling.
struct UniversalMessengerThreadView: View {
    let conversation: MessengerConversation

    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var voipManager = PartnerVoipCallManager.shared
    @StateObject private var voiceRecorder = PartnerVoiceNoteRecorder()

    @State private var draftText: String = ""
    @State private var replyingTo: MessengerMessage?
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showPhotoPicker: Bool = false
    @State private var showDocumentImporter: Bool = false
    @State private var showCreatePollSheet: Bool = false
    @State private var showScheduleMessageSheet: Bool = false
    @State private var showLocationShareSheet: Bool = false
    @State private var forwardTargetMessage: MessengerMessage?
    @State private var editTargetMessage: MessengerMessage?
    @State private var deleteTargetMessage: MessengerMessage?
    @State private var showDeleteMessageAlert: Bool = false
    @State private var showScheduledOutboxSheet: Bool = false
    @State private var showReportConversationAlert: Bool = false
    @State private var showBlockUserAlert: Bool = false
    @State private var showClearChatAlert: Bool = false
    @State private var reportTargetMessage: MessengerMessage?
    @State private var showReportMessageAlert: Bool = false
    @State private var realtimeDeltaRefreshTask: Task<Void, Never>?
    @FocusState private var isComposerFocused: Bool

    private var threadMessages: [MessengerMessage] {
        viewModel.messages(for: conversation.id)
    }

    private var threadScheduledMessages: [PartnerScheduledMessageItem] {
        viewModel.scheduledMessages(for: conversation.id)
    }

    private func messageBubbleRow(for message: MessengerMessage) -> some View {
        MessengerBubbleView(
            message: message,
            onReply: {
                PartnerHaptics.lightImpact()
                replyingTo = message
                isComposerFocused = true
            },
            onRetry: {
                Task {
                    await viewModel.retryFailedMessage(message, in: conversation)
                }
            },
            onReport: {
                PartnerHaptics.lightImpact()
                reportTargetMessage = message
                showReportMessageAlert = true
            },
            onReact: { emoji in
                Task {
                    await viewModel.reactToMessage(message, emoji: emoji, in: conversation)
                }
            },
            onToggleStar: {
                Task {
                    await viewModel.toggleStarMessage(message, in: conversation.id)
                }
            },
            onForward: {
                PartnerHaptics.lightImpact()
                forwardTargetMessage = message
            },
            onEdit: {
                PartnerHaptics.lightImpact()
                editTargetMessage = message
            },
            onDelete: {
                PartnerHaptics.lightImpact()
                deleteTargetMessage = message
                showDeleteMessageAlert = true
            },
            onVotePoll: { option, index in
                Task {
                    await viewModel.voteOnPoll(
                        message: message,
                        option: option,
                        optionIndex: index,
                        in: conversation
                    )
                }
            }
        )
        .id(message.id)
    }

    private var threadBaseLayout: some View {
        VStack(spacing: 0) {
            lockedPeerStatusBanner

            if !threadScheduledMessages.isEmpty {
                scheduledOutboxBanner
            }

            Divider()

            ScrollViewReader { scrollProxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        if threadMessages.isEmpty {
                            emptyThreadStarterCard
                        } else {
                            ForEach(threadMessages) { message in
                                messageBubbleRow(for: message)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: threadMessages.count) { _, _ in
                    scrollToBottom(proxy: scrollProxy, animated: true)
                }
                .onAppear {
                    scrollToBottom(proxy: scrollProxy, animated: false)
                }
                .onDisappear {
                    realtimeDeltaRefreshTask?.cancel()
                    realtimeDeltaRefreshTask = nil
                    if voiceRecorder.isRecording {
                        voiceRecorder.cancelRecording()
                    }
                    PartnerSoketiRealtimeClient.shared.unsubscribeConversation()
                }
            }

            Divider()

            composerContainer
        }
        .background(PartnerHubTheme.pageBackground.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 8) {
                    PartnerPeerAvatarView(
                        name: conversation.peerName,
                        avatarPath: conversation.peerAvatar,
                        size: 32,
                        isSupport: conversation.isSupport
                    )
                    VStack(alignment: .leading, spacing: 1) {
                        Text(conversation.peerName)
                            .font(.system(size: 15, weight: .bold))
                            .lineLimit(1)
                        if viewModel.isPeerTyping(in: conversation) {
                            Text("typing…")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(PartnerHubTheme.royalBlue)
                                .lineLimit(1)
                        } else {
                            Text(conversation.isSupport ? "Official Partner Support" : "Verified \(conversation.peerRole)")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(PartnerHubTheme.emerald)
                                .lineLimit(1)
                        }
                    }
                }
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    initiateCall(video: false)
                } label: {
                    Image(systemName: "phone.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(PartnerHubTheme.emerald)
                }
                .accessibilityLabel("Voice Call")

                Button {
                    initiateCall(video: true)
                } label: {
                    Image(systemName: "video.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(PartnerHubTheme.royalBlue)
                }
                .accessibilityLabel("Video Call")

                Menu {
                    Button(role: .destructive) {
                        showReportConversationAlert = true
                    } label: {
                        Label("Report User / Conversation", systemImage: "exclamationmark.bubble")
                    }

                    Button(role: .destructive) {
                        showBlockUserAlert = true
                    } label: {
                        Label("Block User", systemImage: "hand.raised")
                    }

                    Button(role: .destructive) {
                        showClearChatAlert = true
                    } label: {
                        Label("Clear Chat", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(PartnerHubTheme.textPrimary)
                }
                .accessibilityLabel("Conversation Safety & Options")
            }
        }
    }

    private var threadWithAlerts: some View {
        threadBaseLayout
            .alert("Report \(conversation.peerName)?", isPresented: $showReportConversationAlert) {
                Button("Cancel", role: .cancel) {}
                Button("Report Conversation", role: .destructive) {
                    Task {
                        await viewModel.reportConversation(
                            conversation,
                            reason: "User reported conversation from Universal Messenger"
                        )
                    }
                }
            } message: {
                Text("Lipslay Trust & Safety reviews all reports within 24 hours under App Store Guideline 1.2 safety standards.")
            }
            .alert("Block \(conversation.peerName)?", isPresented: $showBlockUserAlert) {
                Button("Cancel", role: .cancel) {}
                Button("Block User", role: .destructive) {
                    Task {
                        _ = await viewModel.blockUser(in: conversation)
                    }
                }
            } message: {
                Text("Blocking removes this conversation and prevents \(conversation.peerName) from messaging or calling you.")
            }
            .alert("Clear Chat History?", isPresented: $showClearChatAlert) {
                Button("Cancel", role: .cancel) {}
                Button("Clear Chat", role: .destructive) {
                    Task {
                        await viewModel.clearChat(for: conversation)
                    }
                }
            } message: {
                Text("This will clear and archive the message history in this thread.")
            }
            .alert("Report Message?", isPresented: $showReportMessageAlert) {
                Button("Cancel", role: .cancel) {
                    reportTargetMessage = nil
                }
                Button("Report Message", role: .destructive) {
                    guard let target = reportTargetMessage else { return }
                    reportTargetMessage = nil
                    Task {
                        await viewModel.reportMessage(
                            target,
                            in: conversation,
                            reason: "User reported individual message in Universal Messenger"
                        )
                    }
                }
            } message: {
                Text("Report this message to Lipslay Trust & Safety for review within 24 hours.")
            }
            .alert("Delete Message?", isPresented: $showDeleteMessageAlert) {
                Button("Cancel", role: .cancel) {
                    deleteTargetMessage = nil
                }
                Button("Delete", role: .destructive) {
                    guard let target = deleteTargetMessage else { return }
                    deleteTargetMessage = nil
                    Task {
                        await viewModel.deleteMessage(target, in: conversation)
                    }
                }
            } message: {
                Text("This message will be permanently deleted from this conversation.")
            }
    }

    var body: some View {
        threadWithAlerts
            .sheet(isPresented: $showCreatePollSheet) {
            PartnerCreatePollSheet(conversation: conversation)
                .environmentObject(viewModel)
        }
        .sheet(isPresented: $showScheduleMessageSheet) {
            PartnerScheduleMessageSheet(
                conversation: conversation,
                initialText: draftText
            ) { scheduledText, scheduledDate in
                viewModel.scheduleChatMessage(in: conversation, text: scheduledText, scheduledAt: scheduledDate)
                if scheduledText == draftText.trimmingCharacters(in: .whitespacesAndNewlines) {
                    draftText = ""
                }
            }
        }
        .sheet(isPresented: $showScheduledOutboxSheet) {
            PartnerScheduledOutboxSheet(conversation: conversation)
                .environmentObject(viewModel)
        }
        .sheet(isPresented: $showLocationShareSheet) {
            PartnerLocationShareSheet { location in
                Task {
                    await viewModel.sendLocationMessage(in: conversation, location: location)
                }
            }
        }
        .sheet(item: $forwardTargetMessage) { msg in
            PartnerForwardMessageSheet(message: msg, currentConversationId: conversation.id)
                .environmentObject(viewModel)
        }
        .sheet(item: $editTargetMessage) { msg in
            PartnerEditMessageSheet(message: msg) { updatedBody in
                Task {
                    await viewModel.editMessage(msg, newBody: updatedBody, in: conversation)
                }
            }
        }
        .fileImporter(
            isPresented: $showDocumentImporter,
            allowedContentTypes: [.pdf, .plainText, .data, .spreadsheet, .presentation, .item],
            allowsMultipleSelection: false
        ) { result in
            handleImportedDocumentResult(result)
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotoItem, matching: .images)
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let rawData = try? await newItem.loadTransferable(type: Data.self),
                   let image = UIImage(data: rawData),
                   let compressed = image.jpegData(compressionQuality: 0.80) {
                    await viewModel.sendPhotoAttachment(in: conversation, jpegData: compressed)
                }
                selectedPhotoItem = nil
            }
        }
        .onChange(of: voiceRecorder.errorMessage) { _, err in
            if let err, !err.isEmpty {
                viewModel.showBanner(err, isError: true)
            }
        }
        // Initial load + Soketi channel subscribe + foreground 3.5s lightweight polling fallback
        .task(id: conversation.id) {
            PartnerSoketiRealtimeClient.shared.subscribeConversation(
                conversationId: conversation.id,
                conversationUuid: conversation.uuid
            )
            await viewModel.loadMessages(for: conversation, deltaOnly: false)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_500_000_000)
                guard !Task.isCancelled else { break }
                if scenePhase == .active {
                    await viewModel.loadMessages(for: conversation, deltaOnly: true)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .partnerSoketiEventReceived)) { notification in
            guard scenePhase == .active else { return }
            let info = notification.userInfo
            let eventName = ((info?["event"] as? String) ?? "").lowercased()
            if eventName.contains("typing") || eventName.contains("status") || eventName.contains("story") {
                return
            }
            let channel = (info?["channel"] as? String) ?? ""
            let eventConvId = info?["conversation_id"] as? String
            guard Self.matchesConversation(conversation, eventConversationId: eventConvId, channel: channel) else {
                return
            }
            realtimeDeltaRefreshTask?.cancel()
            realtimeDeltaRefreshTask = Task {
                try? await Task.sleep(nanoseconds: 600_000_000)
                guard !Task.isCancelled, scenePhase == .active else { return }
                await viewModel.loadMessages(for: conversation, deltaOnly: true)
            }
        }
    }

    private static func matchesConversation(
        _ conversation: MessengerConversation,
        eventConversationId: String?,
        channel: String
    ) -> Bool {
        var candidates: Set<String> = []
        let cleanId = conversation.id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !cleanId.isEmpty {
            candidates.insert(cleanId)
        }
        let cleanUuid = conversation.uuid.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !cleanUuid.isEmpty {
            candidates.insert(cleanUuid)
            for prefix in ["chat.conversation.", "messenger.conversation."] {
                if cleanUuid.hasPrefix(prefix) {
                    candidates.insert(String(cleanUuid.dropFirst(prefix.count)))
                }
            }
        }
        if let numId = conversation.numericId, numId > 0 {
            candidates.insert(String(numId))
            candidates.insert("chat.conversation.\(numId)")
        }

        if let rawConvId = eventConversationId?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !rawConvId.isEmpty,
           candidates.contains(rawConvId) {
            return true
        }

        let cleanChannel = channel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let channelPrefixes = [
            "private-chat.conversation.",
            "chat.conversation.",
            "private-messenger.conversation.",
            "messenger.conversation."
        ]
        for prefix in channelPrefixes where cleanChannel.hasPrefix(prefix) {
            let tail = String(cleanChannel.dropFirst(prefix.count))
            if candidates.contains(tail) {
                return true
            }
        }
        return false
    }

    private var scheduledOutboxBanner: some View {
        Button {
            showScheduledOutboxSheet = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(PartnerHubTheme.amber)
                Text("\(threadScheduledMessages.count) scheduled message\(threadScheduledMessages.count == 1 ? "" : "s") queued")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(PartnerHubTheme.textPrimary)
                Spacer()
                Text("Manage")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(PartnerHubTheme.royalBlue)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(PartnerHubTheme.amber.opacity(0.10))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Subviews

    private var lockedPeerStatusBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 12))
                .foregroundStyle(PartnerHubTheme.emerald)
            Text("Protected Lipslay Partner Thread • All bookings & commissions settle after 48h verification.")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(PartnerHubTheme.cardBackground)
    }

    private var emptyThreadStarterCard: some View {
        VStack(spacing: 12) {
            PartnerPeerAvatarView(
                name: conversation.peerName,
                avatarPath: conversation.peerAvatar,
                size: 58,
                isSupport: conversation.isSupport
            )
            Text("Direct Chat with \(conversation.peerName)")
                .font(.subheadline.weight(.bold))
            Text("Ask about Reel collaborations, custom promo codes, service availability, or campaign details.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            HStack(spacing: 8) {
                quickPromptPill("Hi! Can we collaborate on a Reel?")
                quickPromptPill("Is a custom promo code available?")
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(PartnerHubTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.top, 24)
    }

    private func quickPromptPill(_ prompt: String) -> some View {
        Button {
            draftText = prompt
            isComposerFocused = true
        } label: {
            Text(prompt)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(PartnerHubTheme.royalBlue)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(PartnerHubTheme.royalBlue.opacity(0.10))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var composerContainer: some View {
        VStack(spacing: 0) {
            if let replyMsg = replyingTo {
                HStack(spacing: 8) {
                    Rectangle()
                        .fill(PartnerHubTheme.royalBlue)
                        .frame(width: 3, height: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Replying to \(replyMsg.isMine ? "yourself" : conversation.peerName)")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(PartnerHubTheme.royalBlue)
                        Text(replyMsg.body)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        replyingTo = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(PartnerHubTheme.cardBackground)
                Divider()
            }

            if voiceRecorder.isRecording {
                voiceRecordingBar
            } else {
                standardTextAndMediaComposerRow
            }
        }
    }

    private var voiceRecordingBar: some View {
        HStack(spacing: 10) {
            Button {
                PartnerHaptics.lightImpact()
                voiceRecorder.cancelRecording()
            } label: {
                Image(systemName: "trash.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(PartnerHubTheme.crimson)
                    .frame(width: 36, height: 36)
                    .background(PartnerHubTheme.crimson.opacity(0.12))
                    .clipShape(Circle())
            }
            .accessibilityLabel("Cancel Voice Note")

            HStack(spacing: 6) {
                Circle()
                    .fill(voiceRecorder.isPaused ? PartnerHubTheme.amber : PartnerHubTheme.crimson)
                    .frame(width: 8, height: 8)
                Text(voiceRecorder.formattedElapsed)
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(.primary)
            }

            HStack(alignment: .center, spacing: 2.5) {
                ForEach(Array(voiceRecorder.meterLevels.enumerated()), id: \.offset) { _, level in
                    Capsule()
                        .fill(PartnerHubTheme.royalBlue)
                        .frame(width: 3, height: max(5, level * 24))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: 26)

            Button {
                PartnerHaptics.lightImpact()
                voiceRecorder.togglePause()
            } label: {
                Image(systemName: voiceRecorder.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.primary)
                    .frame(width: 34, height: 34)
                    .background(PartnerHubTheme.inputBackground)
                    .clipShape(Circle())
            }
            .accessibilityLabel(voiceRecorder.isPaused ? "Resume Recording" : "Pause Recording")

            Button {
                sendRecordedVoiceNote()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(PartnerHubTheme.royalBlue)
            }
            .accessibilityLabel("Send Voice Note")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(PartnerHubTheme.cardBackground)
    }

    private var standardTextAndMediaComposerRow: some View {
        let trimmedDraft = draftText.trimmingCharacters(in: .whitespacesAndNewlines)

        return HStack(alignment: .bottom, spacing: 9) {
            Menu {
                Button {
                    showPhotoPicker = true
                } label: {
                    Label("Send Photo from Library", systemImage: "photo.on.rectangle")
                }

                Button {
                    showDocumentImporter = true
                } label: {
                    Label("Send Document (PDF / File)", systemImage: "doc.fill")
                }

                Button {
                    startVoiceNoteRecording()
                } label: {
                    Label("Record Voice Note (.m4a)", systemImage: "mic.fill")
                }

                Divider()

                Button {
                    showCreatePollSheet = true
                } label: {
                    Label("Create Poll", systemImage: "chart.bar.doc.horizontal")
                }

                Button {
                    showLocationShareSheet = true
                } label: {
                    Label("Share Location Card", systemImage: "location.fill")
                }

                Button {
                    showScheduleMessageSheet = true
                } label: {
                    Label("Schedule Message", systemImage: "calendar.badge.clock")
                }

                Divider()

                Button {
                    guard viewModel.requireAuthForCreatorShare() else { return }
                    let shareLink = viewModel.latestGeneratedLink?.shortUrl
                        ?? viewModel.offers.first?.effectiveShareUrl(partnerCode: viewModel.currentUser?.partnerCode)
                        ?? viewModel.resolvedBioShopUrl
                    draftText = draftText.isEmpty ? "Here is my partner tracking link: \(shareLink)" : "\(draftText) \(shareLink)"
                } label: {
                    Label("Insert My Tracking Link", systemImage: "link.badge.plus")
                }

                Button {
                    draftText = "Hello \(conversation.peerName), I am promoting your profile via Lipslay Partner Hub and wanted to coordinate our upcoming Reel campaign."
                } label: {
                    Label("Insert Campaign Greeting", systemImage: "sparkles")
                }
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(PartnerHubTheme.royalBlue)
                    .padding(.bottom, 4)
            }

            TextField("Message \(conversation.peerName)…", text: $draftText, axis: .vertical)
                .lineLimit(1...5)
                .focused($isComposerFocused)
                .padding(.horizontal, 13)
                .padding(.vertical, 9)
                .background(PartnerHubTheme.inputBackground)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

            if trimmedDraft.isEmpty {
                Button {
                    startVoiceNoteRecording()
                } label: {
                    Image(systemName: "mic.circle.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(PartnerHubTheme.royalBlue)
                        .padding(.bottom, 2)
                }
                .accessibilityLabel("Record Voice Note")
            } else {
                Button {
                    dispatchCurrentDraft()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(PartnerHubTheme.royalBlue)
                        .padding(.bottom, 2)
                }
                .accessibilityLabel("Send Message")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(PartnerHubTheme.cardBackground)
    }

    // MARK: - Actions

    private func initiateCall(video: Bool) {
        guard PartnerActionDebouncer.shared.allow("chat.initiate_call") else { return }
        guard viewModel.requireAuthForCreatorShare(
            video ? "Sign in to start an encrypted HD video call." : "Sign in to start an encrypted voice call."
        ) else {
            return
        }
        if voiceRecorder.isRecording {
            voiceRecorder.cancelRecording()
        }
        isComposerFocused = false
        PartnerHaptics.lightImpact()
        Task {
            let started = await voipManager.startOutgoingCall(conversation: conversation, video: video)
            if started == nil, let err = voipManager.callErrorMessage {
                viewModel.showBanner(err, isError: true)
            }
        }
    }

    private func startVoiceNoteRecording() {
        guard viewModel.requireAuthForCreatorShare("Sign in to record and send voice notes.") else {
            return
        }
        guard voipManager.activeCall == nil else {
            viewModel.showBanner("End your active call before recording a voice note.", isError: true)
            return
        }
        isComposerFocused = false
        PartnerHaptics.lightImpact()
        voiceRecorder.startRecording()
    }

    private func sendRecordedVoiceNote() {
        guard PartnerActionDebouncer.shared.allow("chat.send_voice_note") else { return }
        PartnerHaptics.lightImpact()
        guard let recorded = voiceRecorder.finishRecording() else {
            viewModel.showBanner("Voice note was too short to send.", isError: true)
            return
        }
        Task {
            await viewModel.sendVoiceAttachment(
                in: conversation,
                m4aData: recorded.data,
                durationSeconds: recorded.durationSeconds
            )
        }
    }

    private func dispatchCurrentDraft() {
        let messageText = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !messageText.isEmpty else { return }
        guard PartnerActionDebouncer.shared.allow("chat.send_message") else { return }
        let activeReply = replyingTo
        draftText = ""
        replyingTo = nil
        PartnerHaptics.lightImpact()

        Task {
            await viewModel.sendChatMessage(
                in: conversation,
                text: messageText,
                replyTo: activeReply
            )
        }
    }

    private func scrollToBottom(proxy: ScrollViewProxy, animated: Bool) {
        guard let lastId = threadMessages.last?.id else { return }
        if animated {
            withAnimation(.easeOut(duration: 0.22)) {
                proxy.scrollTo(lastId, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(lastId, anchor: .bottom)
        }
    }

    private func handleImportedDocumentResult(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let err):
            viewModel.showBanner(err.localizedDescription, isError: true)
        case .success(let urls):
            guard let url = urls.first else { return }
            let didStartScope = url.startAccessingSecurityScopedResource()
            defer {
                if didStartScope { url.stopAccessingSecurityScopedResource() }
            }
            guard let data = try? Data(contentsOf: url), !data.isEmpty else {
                viewModel.showBanner("Could not read selected document.", isError: true)
                return
            }
            if data.count > 20 * 1024 * 1024 {
                viewModel.showBanner("Document exceeds 20 MB limit.", isError: true)
                return
            }
            let filename = url.lastPathComponent.isEmpty ? "document.pdf" : url.lastPathComponent
            let ext = url.pathExtension.lowercased()
            let mimeType: String = {
                if let utType = UTType(filenameExtension: ext),
                   let preferred = utType.preferredMIMEType {
                    return preferred
                }
                return ext == "pdf" ? "application/pdf" : "application/octet-stream"
            }()
            Task {
                await viewModel.sendDocumentAttachment(
                    in: conversation,
                    fileData: data,
                    filename: filename,
                    mimeType: mimeType
                )
            }
        }
    }
}

// MARK: - Message Bubble View (`LOCK-125` Optimistic + Real Read Ticks + Voice Note `1x/1.5x/2x`)

private struct MessengerBubbleView: View {
    let message: MessengerMessage
    let onReply: () -> Void
    let onRetry: () -> Void
    let onReport: () -> Void
    let onReact: (String) -> Void
    let onToggleStar: () -> Void
    let onForward: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    let onVotePoll: (PartnerMessengerPollOption, Int) -> Void

    private static let messengerReadTickBlue = Color(red: 0.145, green: 0.490, blue: 0.980)
    private static let quickReactionEmojis = ["👍", "❤️", "😂", "😮", "😢", "🙏"]

    private var resolvedMediaURL: URL? {
        guard let normalized = PartnerURLNormalizer.normalizeAssetURL(message.mediaUrl) else {
            return nil
        }
        return URL(string: normalized)
    }

    private var isAudioAttachment: Bool {
        let lowerType = message.messageType.lowercased()
        if lowerType == "audio" || lowerType == "voice" || lowerType == "voice_note" {
            return true
        }
        guard let cleanPath = message.mediaUrl?.components(separatedBy: "?").first?.lowercased() else {
            return false
        }
        return [".m4a", ".mp3", ".aac", ".wav", ".ogg", ".caf"].contains { cleanPath.hasSuffix($0) }
    }

    private var isDocumentAttachment: Bool {
        let lowerType = message.messageType.lowercased()
        if lowerType == "document" || lowerType == "file" || lowerType == "pdf" {
            return true
        }
        if message.attachmentFileName != nil && !isAudioAttachment {
            let cleanPath = message.mediaUrl?.components(separatedBy: "?").first?.lowercased() ?? ""
            let isImg = [".jpg", ".jpeg", ".png", ".gif", ".webp", ".heic"].contains { cleanPath.hasSuffix($0) }
            return !isImg
        }
        return false
    }

    private var shouldShowTextBody: Bool {
        guard !message.body.isEmpty else { return false }
        if isAudioAttachment && resolvedMediaURL != nil && message.body.hasPrefix("🎤 Voice Note") {
            return false
        }
        if message.poll != nil && message.body.hasPrefix("📊 Poll:") {
            return false
        }
        if message.location != nil && message.body.hasPrefix("📍") {
            return false
        }
        if isDocumentAttachment && message.body.hasPrefix("📄") {
            return false
        }
        return true
    }

    var body: some View {
        HStack {
            if message.isMine { Spacer(minLength: 48) }

            VStack(alignment: message.isMine ? .trailing : .leading, spacing: 4) {
                VStack(alignment: .leading, spacing: 6) {
                    if let quote = message.replyPreview, !quote.isEmpty {
                        Text(quote)
                            .font(.caption)
                            .foregroundStyle(message.isMine ? .white.opacity(0.9) : .secondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(message.isMine ? Color.black.opacity(0.18) : PartnerHubTheme.inputBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }

                    if let poll = message.poll {
                        pollBubbleContent(poll)
                    } else if let location = message.location {
                        locationCardContent(location)
                    } else if isAudioAttachment, let audioURL = resolvedMediaURL {
                        PartnerVoiceNotePlaybackPill(
                            audioURL: audioURL,
                            fallbackDurationSeconds: message.audioDurationSeconds,
                            isMine: message.isMine
                        )
                    } else if isDocumentAttachment {
                        documentCardContent
                    } else if let mediaURL = resolvedMediaURL {
                        AsyncImage(url: mediaURL) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .scaledToFill()
                                    .frame(maxWidth: 220, maxHeight: 220)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            case .failure:
                                HStack(spacing: 6) {
                                    Image(systemName: "photo.badge.exclamationmark")
                                    Text("Unable to load attachment")
                                        .font(.caption)
                                }
                                .foregroundStyle(message.isMine ? Color.white.opacity(0.85) : .secondary)
                                .padding(8)
                            default:
                                HStack(spacing: 6) {
                                    ProgressView()
                                    Text("Loading attachment…")
                                        .font(.caption)
                                }
                                .padding(8)
                            }
                        }
                    }

                    if shouldShowTextBody {
                        Text(message.body)
                            .font(.system(size: 15))
                            .foregroundStyle(message.isMine ? .white : .primary)
                    }
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 9)
                .background(
                    message.isMine
                        ? (message.deliveryState == .failed ? PartnerHubTheme.crimson.opacity(0.88) : PartnerHubTheme.royalBlue)
                        : PartnerHubTheme.cardBackground
                )
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(message.isMine ? Color.clear : PartnerHubTheme.subtleBorder, lineWidth: 0.75)
                )
                .contextMenu {
                    Menu("React") {
                        ForEach(Self.quickReactionEmojis, id: \.self) { emoji in
                            Button(emoji) {
                                onReact(emoji)
                            }
                        }
                    }

                    Button(action: onReply) {
                        Label("Reply", systemImage: "arrowshape.turn.up.left")
                    }

                    Button(action: onToggleStar) {
                        Label(
                            message.isStarred ? "Unstar Message" : "Star Message",
                            systemImage: message.isStarred ? "star.slash" : "star"
                        )
                    }

                    if !message.body.isEmpty {
                        Button(action: onForward) {
                            Label("Forward", systemImage: "arrowshape.turn.up.right")
                        }
                    }

                    if message.canEditWithin15Minutes {
                        Button(action: onEdit) {
                            Label("Edit Message", systemImage: "pencil")
                        }
                    }

                    if !message.body.isEmpty {
                        Button {
                            UIPasteboard.general.string = message.body
                        } label: {
                            Label("Copy", systemImage: "doc.on.doc")
                        }
                    }

                    Divider()

                    Button(role: .destructive, action: onReport) {
                        Label("Report Message", systemImage: "exclamationmark.bubble")
                    }

                    if message.isMine {
                        Button(role: .destructive, action: onDelete) {
                            Label("Delete Message", systemImage: "trash")
                        }
                    }
                }

                if !message.reactions.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(message.reactions) { rx in
                            Button {
                                onReact(rx.emoji)
                            } label: {
                                HStack(spacing: 3) {
                                    Text(rx.emoji)
                                        .font(.system(size: 12))
                                    if rx.count > 1 {
                                        Text("\(rx.count)")
                                            .font(.system(size: 10.5, weight: .bold))
                                            .foregroundStyle(rx.reactedByMe ? PartnerHubTheme.royalBlue : .secondary)
                                    }
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(
                                    rx.reactedByMe
                                        ? PartnerHubTheme.royalBlue.opacity(0.15)
                                        : PartnerHubTheme.cardBackground
                                )
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule()
                                        .strokeBorder(PartnerHubTheme.subtleBorder, lineWidth: 0.7)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Delivery Timestamp / Starred / Edited / Sent `✓` / Delivered `✓✓` / Read Blue `✓✓` / `FAILED — Tap to Retry`
                HStack(spacing: 5) {
                    if message.deliveryState == .failed {
                        Button(action: onRetry) {
                            HStack(spacing: 4) {
                                Image(systemName: "exclamationmark.arrow.circlepath")
                                Text("FAILED — Tap to Retry")
                            }
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(PartnerHubTheme.crimson)
                        }
                        .buttonStyle(.plain)
                    } else {
                        if message.isStarred {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(PartnerHubTheme.amber)
                        }
                        if message.isEdited {
                            Text("edited")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        if !message.createdAt.isEmpty {
                            Text(message.createdAt.count > 16 ? String(message.createdAt.suffix(8)) : message.createdAt)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        if message.isMine {
                            if message.deliveryState == .sending {
                                ProgressView()
                                    .scaleEffect(0.6)
                            } else if message.isRead || message.readAt != nil {
                                Text("✓✓")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(Self.messengerReadTickBlue)
                                    .accessibilityLabel("Read")
                            } else if message.deliveryState == .delivered {
                                Text("✓✓")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel("Delivered")
                            } else {
                                Text("✓")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel("Sent")
                            }
                        }
                    }
                }
            }

            if !message.isMine { Spacer(minLength: 48) }
        }
    }

    private func pollBubbleContent(_ poll: PartnerMessengerPollData) -> some View {
        let totalVotes = max(1, poll.totalVotes)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "chart.bar.doc.horizontal.fill")
                    .font(.caption.weight(.bold))
                Text(poll.question)
                    .font(.system(size: 14, weight: .bold))
            }
            .foregroundStyle(message.isMine ? .white : PartnerHubTheme.textPrimary)

            ForEach(Array(poll.options.enumerated()), id: \.offset) { idx, option in
                let ratio = poll.totalVotes > 0 ? Double(option.votesCount) / Double(totalVotes) : 0.0
                Button {
                    onVotePoll(option, idx)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Image(systemName: option.isSelectedByMe ? "checkmark.circle.fill" : "circle")
                                .font(.caption.weight(.bold))
                            Text(option.text)
                                .font(.system(size: 13, weight: .semibold))
                                .multilineTextAlignment(.leading)
                            Spacer()
                            Text("\(option.votesCount)")
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(message.isMine ? Color.white.opacity(0.20) : PartnerHubTheme.subtleSurface)
                                    .frame(height: 5)
                                Capsule()
                                    .fill(message.isMine ? Color.white : PartnerHubTheme.royalBlue)
                                    .frame(width: max(4, geo.size.width * ratio), height: 5)
                            }
                        }
                        .frame(height: 5)
                    }
                    .foregroundStyle(message.isMine ? .white : PartnerHubTheme.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(message.isMine ? Color.black.opacity(0.18) : PartnerHubTheme.subtleSurface.opacity(0.65))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            Text("\(poll.totalVotes) vote\(poll.totalVotes == 1 ? "" : "s") • \(poll.allowMultiple ? "Multiple choice" : "Tap to vote")")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(message.isMine ? .white.opacity(0.80) : .secondary)
        }
        .frame(minWidth: 215)
    }

    private func locationCardContent(_ location: PartnerMessageLocation) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "mappin.and.ellipse")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(message.isMine ? PartnerHubTheme.champagneLight : PartnerHubTheme.royalBlue)
                    .frame(width: 34, height: 34)
                    .background(message.isMine ? Color.black.opacity(0.22) : PartnerHubTheme.royalBlue.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(location.name)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(message.isMine ? .white : .primary)
                    if !location.address.isEmpty {
                        Text(location.address)
                            .font(.caption2)
                            .foregroundStyle(message.isMine ? .white.opacity(0.82) : .secondary)
                    }
                    Text(String(format: "%.4f, %.4f", location.latitude, location.longitude))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(message.isMine ? .white.opacity(0.70) : .secondary)
                }
            }

            if let mapsURL = location.appleMapsURL {
                Link(destination: mapsURL) {
                    HStack(spacing: 4) {
                        Image(systemName: "map.fill")
                        Text("Open in Apple Maps")
                    }
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(message.isMine ? PartnerHubTheme.obsidianDeep : .white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(message.isMine ? AnyShapeStyle(PartnerHubTheme.champagneGradient) : AnyShapeStyle(PartnerHubTheme.royalBlue))
                    .clipShape(Capsule())
                }
            }
        }
        .frame(minWidth: 205, alignment: .leading)
    }

    private var documentCardContent: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.text.fill")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(message.isMine ? PartnerHubTheme.champagneLight : PartnerHubTheme.royalBlue)
                .frame(width: 38, height: 38)
                .background(message.isMine ? Color.black.opacity(0.20) : PartnerHubTheme.royalBlue.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(message.attachmentFileName ?? "Document Attachment")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(message.isMine ? .white : .primary)
                    .lineLimit(1)
                if let size = message.attachmentFileSize, !size.isEmpty {
                    Text(size)
                        .font(.caption2)
                        .foregroundStyle(message.isMine ? .white.opacity(0.78) : .secondary)
                }
            }

            Spacer(minLength: 4)

            if let url = resolvedMediaURL {
                Link(destination: url) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.title3)
                        .foregroundStyle(message.isMine ? .white : PartnerHubTheme.royalBlue)
                }
            }
        }
        .frame(minWidth: 205)
    }
}

// MARK: - `.m4a` AAC Voice Note Recorder (`AVAudioRecorder`)

@MainActor
final class PartnerVoiceNoteRecorder: NSObject, ObservableObject {
    @Published var isRecording: Bool = false
    @Published var isPaused: Bool = false
    @Published var elapsedSeconds: Int = 0
    @Published var meterLevels: [CGFloat] = Array(repeating: 0.22, count: 18)
    @Published var errorMessage: String?

    private var recorder: AVAudioRecorder?
    private var currentFileURL: URL?
    private var meterTimerTask: Task<Void, Never>?

    var formattedElapsed: String {
        let mins = elapsedSeconds / 60
        let secs = elapsedSeconds % 60
        return String(format: "%d:%02d", mins, secs)
    }

    func startRecording() {
        errorMessage = nil
        let permission = AVAudioApplication.shared.recordPermission
        if permission == .denied {
            errorMessage = "Microphone access is disabled. Please enable Microphone in iOS Settings."
            return
        }
        if permission == .undetermined {
            Task {
                let granted = await AVAudioApplication.requestRecordPermission()
                await MainActor.run {
                    if granted {
                        self.beginRecorderSession()
                    } else {
                        self.errorMessage = "Microphone permission is required to record voice notes."
                    }
                }
            }
            return
        }
        beginRecorderSession()
    }

    private func beginRecorderSession() {
        cancelRecording()

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true, options: .notifyOthersOnDeactivation)

            let fileURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("partner_vn_rec_\(UUID().uuidString).m4a")
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 64_000,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]
            let rec = try AVAudioRecorder(url: fileURL, settings: settings)
            rec.isMeteringEnabled = true
            rec.prepareToRecord()
            guard rec.record() else {
                errorMessage = "Could not start microphone recording."
                return
            }

            recorder = rec
            currentFileURL = fileURL
            elapsedSeconds = 0
            isPaused = false
            isRecording = true
            meterLevels = Array(repeating: 0.22, count: 18)
            startMeterLoop()
        } catch {
            errorMessage = "Unable to record voice note: \(error.localizedDescription)"
            cancelRecording()
        }
    }

    func togglePause() {
        guard let recorder else { return }
        if isPaused {
            recorder.record()
            isPaused = false
        } else {
            recorder.pause()
            isPaused = true
        }
    }

    func cancelRecording() {
        meterTimerTask?.cancel()
        meterTimerTask = nil
        recorder?.stop()
        recorder = nil
        if let url = currentFileURL {
            try? FileManager.default.removeItem(at: url)
        }
        currentFileURL = nil
        isRecording = false
        isPaused = false
        elapsedSeconds = 0
        if PartnerVoipCallManager.shared.activeCall == nil {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func finishRecording() -> (data: Data, durationSeconds: Int)? {
        meterTimerTask?.cancel()
        meterTimerTask = nil
        let recordedDuration = max(1, Int((recorder?.currentTime ?? Double(elapsedSeconds)).rounded()))
        recorder?.stop()
        recorder = nil

        let targetURL = currentFileURL
        currentFileURL = nil
        isRecording = false
        isPaused = false
        elapsedSeconds = 0
        if PartnerVoipCallManager.shared.activeCall == nil {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }

        guard let url = targetURL,
              let data = try? Data(contentsOf: url),
              data.count > 256 else {
            if let url = targetURL {
                try? FileManager.default.removeItem(at: url)
            }
            return nil
        }
        try? FileManager.default.removeItem(at: url)
        return (data, recordedDuration)
    }

    private func startMeterLoop() {
        meterTimerTask?.cancel()
        meterTimerTask = Task { [weak self] in
            var tickCount = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 125_000_000)
                guard !Task.isCancelled, let self else { break }
                guard self.isRecording else { break }
                if !self.isPaused, let rec = self.recorder {
                    rec.updateMeters()
                    let db = rec.averagePower(forChannel: 0)
                    let clamped = max(-50.0, min(0.0, Double(db)))
                    let normalized = CGFloat((clamped + 50.0) / 50.0)
                    var next = self.meterLevels
                    if !next.isEmpty {
                        next.removeFirst()
                    }
                    next.append(max(0.18, min(1.0, normalized)))
                    self.meterLevels = next

                    tickCount += 1
                    if tickCount >= 8 {
                        tickCount = 0
                        self.elapsedSeconds += 1
                    }
                }
            }
        }
    }
}

// MARK: - `AVPlayer` Voice Note Playback Pill (`1x / 1.5x / 2x` Speed Toggle)

struct PartnerVoiceNotePlaybackPill: View {
    let audioURL: URL
    let fallbackDurationSeconds: Int?
    let isMine: Bool

    @StateObject private var controller = PartnerVoiceNotePlayerController()

    private static let waveformHeights: [CGFloat] = [
        0.35, 0.62, 0.48, 0.85, 0.56, 0.92, 0.44, 0.76, 0.98, 0.60,
        0.42, 0.80, 0.68, 0.90, 0.50, 0.72, 0.58, 0.40
    ]

    var body: some View {
        HStack(spacing: 10) {
            Button {
                PartnerHaptics.lightImpact()
                controller.togglePlayback(url: audioURL)
            } label: {
                Image(systemName: controller.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(isMine ? .white : PartnerHubTheme.royalBlue)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(controller.isPlaying ? "Pause Voice Note" : "Play Voice Note")

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .center, spacing: 2.5) {
                    let barCount = Self.waveformHeights.count
                    ForEach(0..<barCount, id: \.self) { idx in
                        let threshold = Double(idx) / Double(max(1, barCount - 1))
                        let isPlayed = controller.progress >= threshold
                        Capsule()
                            .fill(
                                isMine
                                    ? (isPlayed ? Color.white : Color.white.opacity(0.38))
                                    : (isPlayed ? PartnerHubTheme.royalBlue : Color.secondary.opacity(0.32))
                            )
                            .frame(width: 3, height: max(5, Self.waveformHeights[idx] * 22))
                    }
                }
                .frame(height: 22)

                Text(controller.timeDisplay(fallbackSeconds: fallbackDurationSeconds))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(isMine ? .white.opacity(0.88) : .secondary)
            }

            Button {
                PartnerHaptics.lightImpact()
                controller.cycleSpeed()
            } label: {
                Text(controller.speedLabel)
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .foregroundStyle(isMine ? PartnerHubTheme.royalBlue : .white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(isMine ? Color.white : PartnerHubTheme.royalBlue)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Playback Speed \(controller.speedLabel)")
        }
        .padding(.vertical, 2)
        .frame(minWidth: 205)
        .onDisappear {
            controller.stopAndCleanup()
        }
    }
}

@MainActor
final class PartnerVoiceNotePlayerController: ObservableObject {
    @Published var isPlaying: Bool = false
    @Published var progress: Double = 0.0
    @Published var currentSeconds: Double = 0.0
    @Published var totalSeconds: Double = 0.0
    @Published private(set) var speedIndex: Int = 0

    private static let supportedRates: [Float] = [1.0, 1.5, 2.0]

    private var player: AVPlayer?
    private var loadedURL: URL?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?

    var currentRate: Float {
        Self.supportedRates[speedIndex % Self.supportedRates.count]
    }

    var speedLabel: String {
        switch currentRate {
        case 1.5: return "1.5x"
        case 2.0: return "2x"
        default: return "1x"
        }
    }

    func timeDisplay(fallbackSeconds: Int?) -> String {
        let resolvedTotal = totalSeconds > 0.2 ? Int(totalSeconds.rounded()) : max(0, fallbackSeconds ?? 0)
        if isPlaying || currentSeconds > 0.1 {
            let cur = Int(currentSeconds.rounded())
            if resolvedTotal > 0 {
                return "\(Self.formatClock(cur)) / \(Self.formatClock(resolvedTotal))"
            }
            return Self.formatClock(cur)
        }
        return resolvedTotal > 0 ? Self.formatClock(resolvedTotal) : "Voice Note"
    }

    func cycleSpeed() {
        speedIndex = (speedIndex + 1) % Self.supportedRates.count
        if isPlaying, let player {
            player.playImmediately(atRate: currentRate)
        }
    }

    func togglePlayback(url: URL) {
        if isPlaying {
            player?.pause()
            isPlaying = false
            return
        }

        if PartnerVoipCallManager.shared.activeCall == nil {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try? AVAudioSession.sharedInstance().setActive(true)
        }

        if loadedURL == url, let existingPlayer = player {
            if progress >= 0.99 {
                existingPlayer.seek(to: .zero)
                progress = 0.0
                currentSeconds = 0.0
            }
            existingPlayer.playImmediately(atRate: currentRate)
            isPlaying = true
            return
        }

        stopAndCleanup()

        let item = AVPlayerItem(url: url)
        item.audioTimePitchAlgorithm = .timeDomain
        let avPlayer = AVPlayer(playerItem: item)
        loadedURL = url
        player = avPlayer

        let interval = CMTime(seconds: 0.1, preferredTimescale: 600)
        timeObserver = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let cur = CMTimeGetSeconds(time)
            Task { @MainActor [weak self] in
                guard let self else { return }
                if cur.isFinite && cur >= 0 {
                    self.currentSeconds = cur
                }
                let durationSeconds = self.player?.currentItem.map { CMTimeGetSeconds($0.duration) } ?? .nan
                if durationSeconds.isFinite && durationSeconds > 0 {
                    self.totalSeconds = durationSeconds
                    self.progress = min(1.0, max(0.0, cur / durationSeconds))
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isPlaying = false
                self.progress = 0.0
                self.currentSeconds = 0.0
                self.player?.seek(to: .zero)
            }
        }

        avPlayer.playImmediately(atRate: currentRate)
        isPlaying = true
    }

    func stopAndCleanup() {
        player?.pause()
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        player = nil
        loadedURL = nil
        isPlaying = false
    }

    private static func formatClock(_ totalSeconds: Int) -> String {
        let mins = max(0, totalSeconds) / 60
        let secs = max(0, totalSeconds) % 60
        return String(format: "%d:%02d", mins, secs)
    }
}

// MARK: - Interactive Poll Composer (`CreatePoll` Android `core-chat` Parity)

struct PartnerCreatePollSheet: View {
    let conversation: MessengerConversation

    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var question: String = ""
    @State private var options: [String] = ["", ""]
    @State private var allowMultiple: Bool = false

    private var validOptions: [String] {
        options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Poll Question") {
                    TextField("Ask a question (e.g. Best slot for Reel shoot?)", text: $question, axis: .vertical)
                        .lineLimit(2...4)
                }

                Section("Options (2–6)") {
                    ForEach(options.indices, id: \.self) { idx in
                        HStack {
                            TextField(
                                "Option \(idx + 1)",
                                text: Binding(
                                    get: { idx < options.count ? options[idx] : "" },
                                    set: { if idx < options.count { options[idx] = $0 } }
                                )
                            )
                            if options.count > 2 {
                                Button(role: .destructive) {
                                    if idx < options.count {
                                        options.remove(at: idx)
                                    }
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(PartnerHubTheme.crimson)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if options.count < 6 {
                        Button {
                            options.append("")
                        } label: {
                            Label("Add Option", systemImage: "plus.circle.fill")
                        }
                    }
                }

                Section("Settings") {
                    Toggle("Allow multiple answers", isOn: $allowMultiple)
                }

                Section {
                    Button {
                        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
                        let opts = validOptions
                        guard !q.isEmpty, opts.count >= 2 else { return }
                        dismiss()
                        Task {
                            await viewModel.sendPollMessage(
                                in: conversation,
                                question: q,
                                options: opts,
                                allowMultiple: allowMultiple
                            )
                        }
                    } label: {
                        HStack {
                            Spacer()
                            Label("Send Interactive Poll", systemImage: "chart.bar.doc.horizontal.fill")
                                .fontWeight(.bold)
                            Spacer()
                        }
                    }
                    .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || validOptions.count < 2)
                }
            }
            .navigationTitle("Create Poll")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Schedule Message Sheet & Outbox Manager

struct PartnerScheduleMessageSheet: View {
    let conversation: MessengerConversation
    let initialText: String
    let onSchedule: (String, Date) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var messageText: String = ""
    @State private var scheduledDate: Date = Date().addingTimeInterval(300)

    var body: some View {
        NavigationStack {
            Form {
                Section("Message for \(conversation.peerName)") {
                    TextField("Enter message to schedule…", text: $messageText, axis: .vertical)
                        .lineLimit(2...5)
                }

                Section("Delivery Date & Time") {
                    DatePicker(
                        "Send At",
                        selection: $scheduledDate,
                        in: Date().addingTimeInterval(60)...,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                }

                Section {
                    Button {
                        let clean = messageText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty else { return }
                        onSchedule(clean, scheduledDate)
                        dismiss()
                    } label: {
                        HStack {
                            Spacer()
                            Label("Queue Scheduled Message", systemImage: "calendar.badge.clock")
                                .fontWeight(.bold)
                            Spacer()
                        }
                    }
                    .disabled(messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("Schedule Message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                if messageText.isEmpty {
                    messageText = initialText
                }
            }
        }
    }
}

struct PartnerScheduledOutboxSheet: View {
    let conversation: MessengerConversation

    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.dismiss) private var dismiss

    private var items: [PartnerScheduledMessageItem] {
        viewModel.scheduledMessages(for: conversation.id)
    }

    var body: some View {
        NavigationStack {
            List {
                if items.isEmpty {
                    Text("No scheduled messages queued for \(conversation.peerName).")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.body)
                                .font(.subheadline.weight(.semibold))
                            Text("Scheduled: \(item.scheduledAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            HStack(spacing: 12) {
                                Button("Send Now") {
                                    Task {
                                        await viewModel.sendScheduledMessageNow(item)
                                    }
                                }
                                .font(.caption.weight(.bold))
                                .foregroundStyle(PartnerHubTheme.royalBlue)

                                Button("Cancel", role: .destructive) {
                                    viewModel.cancelScheduledMessage(id: item.id)
                                }
                                .font(.caption.weight(.bold))
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 2)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .navigationTitle("Scheduled Outbox")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Location Card Sharing Sheet

struct PartnerLocationShareSheet: View {
    let onSendLocation: (PartnerMessageLocation) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var placeName: String = "Dubai Marina Walk"
    @State private var address: String = "Dubai, UAE"
    @State private var latitudeText: String = "25.0805"
    @State private var longitudeText: String = "55.1403"

    private let presets: [PartnerMessageLocation] = [
        PartnerMessageLocation(name: "Dubai Marina Walk", address: "Dubai Marina, Dubai, UAE", latitude: 25.0805, longitude: 55.1403),
        PartnerMessageLocation(name: "Downtown Dubai / Dubai Mall", address: "Sheikh Mohammed bin Rashid Blvd, Dubai", latitude: 25.1972, longitude: 55.2744),
        PartnerMessageLocation(name: "Jumeirah Beach Residence (JBR)", address: "The Walk, JBR, Dubai", latitude: 25.0772, longitude: 55.1332),
        PartnerMessageLocation(name: "Palm Jumeirah Crescent", address: "Palm Jumeirah, Dubai, UAE", latitude: 25.1124, longitude: 55.1390),
        PartnerMessageLocation(name: "Abu Dhabi Corniche", address: "Corniche Rd, Abu Dhabi, UAE", latitude: 24.4764, longitude: 54.3422),
        PartnerMessageLocation(name: "Sharjah Al Majaz Waterfront", address: "Al Majaz, Sharjah, UAE", latitude: 25.3316, longitude: 55.3879)
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("UAE Emirate & Landmark Presets") {
                    ForEach(presets, id: \.name) { preset in
                        Button {
                            placeName = preset.name
                            address = preset.address
                            latitudeText = String(preset.latitude)
                            longitudeText = String(preset.longitude)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(preset.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text(preset.address)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if placeName == preset.name {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(PartnerHubTheme.royalBlue)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                Section("Custom Location / Coordinates") {
                    TextField("Location / Studio Name", text: $placeName)
                    TextField("Area / Street Address", text: $address)
                    HStack {
                        TextField("Latitude", text: $latitudeText)
                            .keyboardType(.decimalPad)
                        TextField("Longitude", text: $longitudeText)
                            .keyboardType(.decimalPad)
                    }
                }

                Section {
                    Button {
                        let lat = Double(latitudeText) ?? 25.2048
                        let lng = Double(longitudeText) ?? 55.2708
                        let loc = PartnerMessageLocation(
                            name: placeName.trimmingCharacters(in: .whitespacesAndNewlines),
                            address: address.trimmingCharacters(in: .whitespacesAndNewlines),
                            latitude: lat,
                            longitude: lng
                        )
                        onSendLocation(loc)
                        dismiss()
                    } label: {
                        HStack {
                            Spacer()
                            Label("Send Location Card", systemImage: "location.fill")
                                .fontWeight(.bold)
                            Spacer()
                        }
                    }
                    .disabled(placeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("Share Location")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Forward Message Sheet

struct PartnerForwardMessageSheet: View {
    let message: MessengerMessage
    let currentConversationId: String

    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.dismiss) private var dismiss

    private var targets: [MessengerConversation] {
        viewModel.conversations.filter { $0.id != currentConversationId && !viewModel.vaultedConversationIds.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            List {
                if targets.isEmpty {
                    Text("No other active conversations available.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(targets) { conv in
                        Button {
                            dismiss()
                            Task {
                                await viewModel.forwardMessage(message, to: conv)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                PartnerPeerAvatarView(
                                    name: conv.peerName,
                                    avatarPath: conv.peerAvatar,
                                    size: 38,
                                    isSupport: conv.isSupport
                                )
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(conv.peerName)
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(.primary)
                                    Text(conv.peerRole)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "arrowshape.turn.up.right.fill")
                                    .foregroundStyle(PartnerHubTheme.royalBlue)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("Forward Message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Edit Message Sheet (Within 15m for Own Text)

struct PartnerEditMessageSheet: View {
    let message: MessengerMessage
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var editedBody: String = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Edit Message") {
                    TextField("Message text", text: $editedBody, axis: .vertical)
                        .lineLimit(2...6)
                }
                Section {
                    Button {
                        let clean = editedBody.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty else { return }
                        onSave(clean)
                        dismiss()
                    } label: {
                        HStack {
                            Spacer()
                            Text("Save Changes")
                                .fontWeight(.bold)
                            Spacer()
                        }
                    }
                    .disabled(editedBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("Edit Message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                editedBody = message.body
            }
        }
        .presentationDetents([.medium])
    }
}
