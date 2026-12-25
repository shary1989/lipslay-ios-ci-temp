import SwiftUI
import UIKit

public struct CallHistoryView: View {
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.dismiss) private var dismiss

    public let showBackButton: Bool

    @State private var filter: CallFilter = .all
    @State private var showGroupSheet: Bool = false
    @State private var showScheduleSheet: Bool = false
    @State private var groupTitle: String = ""
    @State private var groupCode: String = ""
    @State private var groupVideo: Bool = true

    @State private var linkIsVideo: Bool = false
    @State private var generatedLink: VCCallLink?
    @State private var isGenerating: Bool = false
    @State private var didCopy: Bool = false

    public init(showBackButton: Bool = false) {
        self.showBackButton = showBackButton
    }

    private var palette: VelCallPalette { store.palette }

    private var goldText: Color {
        palette.isDark ? palette.gold : palette.goldInk
    }

    private var onGold: Color {
        palette.isDark ? palette.bg : Color.white
    }

    private enum CallFilter: String, CaseIterable, Identifiable {
        case all
        case missed
        case video
        case audio

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return "All"
            case .missed: return "Missed"
            case .video: return "Video"
            case .audio: return "Audio"
            }
        }

        var icon: String {
            switch self {
            case .all: return "clock.arrow.circlepath"
            case .missed: return "phone.down.fill"
            case .video: return "video.fill"
            case .audio: return "phone.fill"
            }
        }
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                palette.bg.ignoresSafeArea()
                VStack(spacing: 0) {
                    topBar
                    contentList
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showGroupSheet) {
                groupSheet
            }
            .sheet(isPresented: $showScheduleSheet) {
                ScheduleCallSheetView(palette: palette)
                    .environmentObject(store)
            }
        }
    }

    private var topBar: some View {
        AtelierGlassTopBar(palette: palette) {
            HStack(spacing: 10) {
                if showBackButton {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(palette.textPrimary)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(palette.surface2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Back")
                }

                Text(store.tr("calls"))
                    .font(.system(size: 22, weight: .bold, design: .serif))
                    .foregroundColor(palette.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Button {
                    VelCallHaptics.selection()
                    showScheduleSheet = true
                } label: {
                    Image(systemName: "calendar.badge.plus")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(goldText)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(palette.goldSoft))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Schedule call")

                Button {
                    showGroupSheet = true
                } label: {
                    Image(systemName: "person.3.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(goldText)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(palette.goldSoft))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Join or start group room")

                Menu {
                    Button(role: .destructive) {
                        store.clearCallHistory()
                        store.showToast("Call history cleared")
                    } label: {
                        Label("Clear call history", systemImage: "trash")
                    }
                    .disabled(store.callLogs.isEmpty)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(palette.textPrimary)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(palette.surface2))
                }
                .accessibilityLabel("More options")
            }
            .padding(.horizontal, 6)
        }
    }

    private var contentList: some View {
        List {
            createLinkCard
                .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 4, trailing: 16))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

            if !store.scheduledCalls.isEmpty {
                scheduledCallsSection
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 4, trailing: 16))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }

            quickCallSection
                .listRowInsets(EdgeInsets(top: 10, leading: 0, bottom: 4, trailing: 0))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

            filterChipsRow
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

            if filteredLogs.isEmpty {
                emptyState
                    .listRowInsets(EdgeInsets(top: 18, leading: 16, bottom: 24, trailing: 16))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            } else {
                ForEach(filteredLogs, id: \.id) { item in
                    callLogRow(item)
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                store.deleteCallLog(item.id)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(palette.bg)
    }

    private var scheduledCallsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "calendar")
                    .font(.caption.bold())
                    .foregroundColor(goldText)
                Text("Scheduled Calls (\(store.scheduledCalls.count))")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(palette.textSecondary)
                Spacer()
            }
            ForEach(store.scheduledCalls.prefix(4)) { sc in
                HStack(spacing: 10) {
                    Image(systemName: sc.isVideo ? "video.fill" : "phone.fill")
                        .foregroundColor(goldText)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(palette.goldSoft))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sc.title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(palette.textPrimary)
                            .lineLimit(1)
                        Text(sc.roomCode)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundColor(palette.textTertiary)
                    }
                    Spacer()
                    ShareLink(item: sc.shareUrl) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(palette.textPrimary)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(palette.surface2))
                    }
                    Button {
                        Task { await store.startOrJoinGroupCall(code: sc.roomCode, title: sc.title, isVideo: sc.isVideo) }
                    } label: {
                        Text("Join")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(onGold)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(palette.gold))
                    }
                    .buttonStyle(.plain)
                    Button {
                        store.deleteScheduledCall(sc.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(palette.textTertiary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.card))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(palette.hairline, lineWidth: 1))
            }
        }
    }

    private var createLinkCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(palette.goldSoft)
                        .frame(width: 44, height: 44)
                    Image(systemName: "link")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(goldText)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("Create call link")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(palette.textPrimary)
                    Text("Share a link for your encrypted VelCall voice or video call")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundColor(palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }

            HStack(spacing: 10) {
                modeToggle
                Spacer(minLength: 6)
                generateButton
            }

            if let created = generatedLink {
                generatedLinkBlock(created)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(palette.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(palette.hairline, lineWidth: 1)
        )
    }

    private var modeToggle: some View {
        HStack(spacing: 4) {
            modePill(title: "Audio", icon: "phone.fill", video: false)
            modePill(title: "Video", icon: "video.fill", video: true)
        }
        .padding(4)
        .background(Capsule().fill(palette.surface2))
        .overlay(Capsule().stroke(palette.hairline, lineWidth: 1))
    }

    private func modePill(title: String, icon: String, video: Bool) -> some View {
        let selected = linkIsVideo == video
        return Button {
            linkIsVideo = video
            didCopy = false
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundColor(selected ? onGold : palette.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                Capsule().fill(selected ? palette.gold : Color.clear)
            )
        }
        .buttonStyle(.plain)
    }

    private var generateButton: some View {
        Button {
            Task { await generateLink() }
        } label: {
            HStack(spacing: 6) {
                if isGenerating {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .scaleEffect(0.7)
                        .tint(onGold)
                } else {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 12, weight: .semibold))
                }
                Text(isGenerating ? "Generating" : "Generate")
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundColor(onGold)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Capsule().fill(palette.gold))
        }
        .buttonStyle(.plain)
        .disabled(isGenerating)
        .accessibilityLabel("Generate call link")
    }

    private func generatedLinkBlock(_ created: VCCallLink) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: created.isVideo ? "video.fill" : "phone.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(goldText)

                Text(created.url)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundColor(palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 6)

                Button {
                    UIPasteboard.general.string = created.url
                    didCopy = true
                    store.showToast("Call link copied")
                } label: {
                    Text(didCopy ? "Copied" : "Copy")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(goldText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(palette.goldSoft))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 10) {
                ShareLink(item: created.url) {
                    HStack(spacing: 5) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Share")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundColor(palette.textPrimary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(palette.card)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(palette.hairline, lineWidth: 1)
                    )
                }

                Button {
                    Task { await startRoomFromLink(created) }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.right.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Start room now")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundColor(onGold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(palette.gold)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(palette.surface2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(palette.hairline, lineWidth: 1)
        )
    }

    private var quickCallSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Quick call")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(palette.textSecondary)
                Spacer(minLength: 0)
                Text("\(directContacts.count)")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(palette.textTertiary)
            }
            .padding(.horizontal, 16)

            if directContacts.isEmpty {
                Text("Open a direct chat to add a quick-call contact here.")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundColor(palette.textTertiary)
                    .padding(.horizontal, 16)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(directContacts, id: \.id) { conv in
                            quickCallCell(conv)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private var directContacts: [VCConversation] {
        Array(store.conversations.filter { !$0.isGroup }.prefix(10))
    }

    private func quickCallCell(_ conv: VCConversation) -> some View {
        Button {
            Task { await callConversation(conv, video: false) }
        } label: {
            VStack(spacing: 6) {
                LuxuryAvatarView(
                    name: conv.title,
                    size: 56,
                    isOnline: conv.isOnline,
                    palette: palette,
                    userId: conv.peerId ?? conv.id,
                    avatarUrl: conv.avatar,
                    hasRing: false,
                    ringSeen: true
                )
                Text(conv.title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(palette.textSecondary)
                    .lineLimit(1)
                    .frame(width: 66)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Call \(conv.title)")
    }

    private var filterChipsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(CallFilter.allCases) { option in
                    filterChip(option)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
    }

    private func filterChip(_ option: CallFilter) -> some View {
        let selected = filter == option
        let count = countFor(option)
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                filter = option
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: option.icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(store.tr(option.rawValue))
                    .font(.system(size: 13, weight: .semibold))
                Text("\(count)")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill(selected ? onGold.opacity(0.22) : palette.surface2)
                    )
            }
            .foregroundColor(selected ? onGold : palette.textSecondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                Capsule().fill(selected ? palette.gold : palette.card)
            )
            .overlay(
                Capsule().stroke(selected ? Color.clear : palette.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(option.title) calls, \(count)")
    }

    private func callLogRow(_ item: VCCallLogItem) -> some View {
        HStack(spacing: 12) {
            LuxuryAvatarView(
                name: item.peerName,
                size: 44,
                isOnline: false,
                palette: palette,
                userId: item.peerId ?? 0,
                avatarUrl: nil,
                hasRing: false,
                ringSeen: true
            )

            VStack(alignment: .leading, spacing: 4) {
                Text(item.peerName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(item.direction == "missed" ? palette.danger : palette.textPrimary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Image(systemName: directionIcon(item))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(item.direction == "missed" ? palette.danger : palette.textTertiary)

                    if item.isVideo {
                        Image(systemName: "video.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(palette.textTertiary)
                    }

                    if item.durationSec > 0 {
                        Text(formatDuration(item.durationSec))
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundColor(palette.textSecondary)
                    }

                    Text(formatTimestamp(item.createdAt))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(palette.textTertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            HStack(spacing: 8) {
                if item.direction == "missed" {
                    Menu {
                        ForEach([
                            "Can't talk right now — will call you soon.",
                            "In a meeting, please text me.",
                            "On my way — calling back in 5 mins."
                        ], id: \.self) { quickText in
                            Button(quickText) {
                                VelCallHaptics.light()
                                Task {
                                    let pid = item.peerId ?? 0
                                    if pid > 0, let conv = await store.openOrCreateDirectChat(with: VCUser(id: pid, name: item.peerName)) {
                                        await store.sendMessage(conversationId: conv.id, text: quickText)
                                        store.showToast("Quick reply sent to \(item.peerName)")
                                    } else if let existing = store.conversations.first(where: { $0.title == item.peerName }) {
                                        await store.sendMessage(conversationId: existing.id, text: quickText)
                                        store.showToast("Quick reply sent to \(item.peerName)")
                                    }
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "bubble.left.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(palette.danger)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(palette.danger.opacity(0.14)))
                    }
                    .accessibilityLabel("Quick reply to missed call from \(item.peerName)")
                }

                callActionButton(
                    icon: "phone.fill",
                    tint: goldText,
                    fill: palette.goldSoft,
                    label: "Voice call \(item.peerName)"
                ) {
                    Task { await callLog(item, video: false) }
                }

                callActionButton(
                    icon: "video.fill",
                    tint: palette.textPrimary,
                    fill: palette.surface2,
                    label: "Video call \(item.peerName)"
                ) {
                    Task { await callLog(item, video: true) }
                }
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(palette.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(palette.hairline, lineWidth: 1)
        )
        .padding(.horizontal, 16)
    }

    private func callActionButton(
        icon: String,
        tint: Color,
        fill: Color,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(tint)
                .frame(width: 34, height: 34)
                .background(Circle().fill(fill))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(palette.goldSoft)
                    .frame(width: 78, height: 78)
                Image(systemName: filter.icon)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundColor(goldText)
            }

            Text(emptyTitle)
                .font(.system(size: 17, weight: .semibold, design: .serif))
                .foregroundColor(palette.textPrimary)
                .multilineTextAlignment(.center)

            Text(emptySubtitle)
                .font(.system(size: 13, weight: .regular))
                .foregroundColor(palette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)

            Button {
                showGroupSheet = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "person.3.fill")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Start a group room")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundColor(onGold)
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .background(Capsule().fill(palette.gold))
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .padding(.horizontal, 12)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(palette.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(palette.hairline, lineWidth: 1)
        )
    }

    private var emptyTitle: String {
        switch filter {
        case .all: return "No calls yet"
        case .missed: return "No missed calls"
        case .video: return "No video calls"
        case .audio: return "No voice calls"
        }
    }

    private var emptySubtitle: String {
        switch filter {
        case .all: return "Place a call from Quick call, create a link, or open a group room to get started."
        case .missed: return "You are all caught up. Missed calls will appear here with a single tap to call back."
        case .video: return "Start an encrypted video call from a quick-call contact or share a video link."
        case .audio: return "Start an encrypted voice call from a quick-call contact or share a voice link."
        }
    }

    private var groupSheet: some View {
        NavigationStack {
            ZStack {
                palette.bg.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        sheetHeader

                        sheetField(
                            title: "Room title",
                            placeholder: "Design standup",
                            text: $groupTitle
                        )

                        sheetField(
                            title: "Room code (optional)",
                            placeholder: "vel-4821",
                            text: $groupCode
                        )

                        groupVideoToggle

                        Button {
                            Task { await startGroupRoom() }
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: groupVideo ? "video.fill" : "phone.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                Text(groupCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                     ? "Start Group Room"
                                     : "Join Group Room")
                                    .font(.system(size: 15, weight: .semibold))
                            }
                            .foregroundColor(onGold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(palette.gold)
                            )
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                    }
                    .padding(16)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var sheetHeader: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(palette.goldSoft)
                    .frame(width: 42, height: 42)
                Image(systemName: "person.3.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(goldText)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Group call room")
                    .font(.system(size: 18, weight: .bold, design: .serif))
                    .foregroundColor(palette.textPrimary)
                Text("Join with a code or start a new encrypted room")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundColor(palette.textSecondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            Button {
                showGroupSheet = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(palette.textSecondary)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(palette.surface2))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
    }

    private var groupVideoToggle: some View {
        HStack(spacing: 10) {
            Button {
                groupVideo = false
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "phone.fill")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Audio")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundColor(!groupVideo ? onGold : palette.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(!groupVideo ? palette.gold : palette.card)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(!groupVideo ? Color.clear : palette.hairline, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)

            Button {
                groupVideo = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "video.fill")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Video")
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundColor(groupVideo ? onGold : palette.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(groupVideo ? palette.gold : palette.card)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(groupVideo ? Color.clear : palette.hairline, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
        }
    }

    private func sheetField(title: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(palette.textSecondary)

            TextField(placeholder, text: text)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(palette.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(palette.surface2)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(palette.hairline, lineWidth: 1)
                )
        }
    }

    private var filteredLogs: [VCCallLogItem] {
        switch filter {
        case .all:
            return store.callLogs
        case .missed:
            return store.callLogs.filter { $0.direction == "missed" }
        case .video:
            return store.callLogs.filter { $0.isVideo }
        case .audio:
            return store.callLogs.filter { !$0.isVideo }
        }
    }

    private func countFor(_ option: CallFilter) -> Int {
        switch option {
        case .all:
            return store.callLogs.count
        case .missed:
            return store.callLogs.filter { $0.direction == "missed" }.count
        case .video:
            return store.callLogs.filter { $0.isVideo }.count
        case .audio:
            return store.callLogs.filter { !$0.isVideo }.count
        }
    }

    private func directionIcon(_ item: VCCallLogItem) -> String {
        switch item.direction {
        case "missed":
            return "phone.down.fill"
        case "outgoing":
            return "arrow.up.right"
        default:
            return "arrow.down.left"
        }
    }

    private func formatDuration(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let minutes = total / 60
        let secs = total % 60
        if minutes >= 60 {
            return String(format: "%d:%02d:%02d", minutes / 60, minutes % 60, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    private func formatTimestamp(_ raw: String) -> String {
        guard let date = CallHistoryView.isoFormatter.date(from: raw)
            ?? CallHistoryView.isoFractionalFormatter.date(from: raw) else {
            return raw
        }
        if Calendar.current.isDateInToday(date) {
            return CallHistoryView.timeFormatter.string(from: date)
        }
        if Calendar.current.isDateInYesterday(date) {
            return "Yesterday"
        }
        return CallHistoryView.dateFormatter.string(from: date)
    }

    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static let isoFractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "h:mm a"
        return formatter
    }()

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d"
        return formatter
    }()

    private func generateLink() async {
        isGenerating = true
        didCopy = false
        let created = await store.generateCallLink(isVideo: linkIsVideo)
        generatedLink = created
        isGenerating = false
        store.showToast("Call link ready")
    }

    private func startRoomFromLink(_ created: VCCallLink) async {
        await store.startOrJoinGroupCall(
            code: created.code,
            title: created.isVideo ? "VelCall Video Room" : "VelCall Voice Room",
            isVideo: created.isVideo
        )
    }

    private func startGroupRoom() async {
        let trimmedCode = groupCode.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = groupTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmedTitle.isEmpty ? "VelCall Room" : trimmedTitle
        showGroupSheet = false
        groupTitle = ""
        groupCode = ""
        await store.startOrJoinGroupCall(
            code: trimmedCode.isEmpty ? nil : trimmedCode,
            title: resolvedTitle,
            isVideo: groupVideo
        )
    }

    private func callConversation(_ conv: VCConversation, video: Bool) async {
        await store.startCallToUser(
            peerId: conv.peerId ?? conv.id,
            peerName: conv.title,
            conversationId: conv.id,
            video: video
        )
    }

    private func callLog(_ item: VCCallLogItem, video: Bool) async {
        await store.startCallToUser(
            peerId: item.peerId ?? 0,
            peerName: item.peerName,
            conversationId: item.conversationId,
            video: video
        )
    }
}