import SwiftUI

public struct ChatsView: View {
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.colorScheme) private var scheme
    @State private var query = ""
    @State private var filter = 0 // 0=All, 1=Unread, 2=Groups
    public let groupsOnly: Bool

    private var palette: VelCallPalette { .forScheme(scheme) }

    private var filtered: [VCConversation] {
        store.conversations.filter { c in
            if groupsOnly && !c.isGroup { return false }
            if !groupsOnly && filter == 1 && c.unreadCount == 0 { return false }
            if !groupsOnly && filter == 2 && !c.isGroup { return false }
            if !query.isEmpty && !c.title.localizedCaseInsensitiveContains(query) { return false }
            return true
        }
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                palette.bg.ignoresSafeArea()
                VStack(spacing: 0) {
                    // Search bar
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundColor(palette.textSecondary)
                        TextField("Search messages or people", text: $query)
                            .font(.system(size: 14))
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .background(RoundedRectangle(cornerRadius: 12).fill(palette.card))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.hairline, lineWidth: 1))
                    .padding(.horizontal, 16)
                    .padding(.top, 6)

                    if !groupsOnly {
                        // Filter pills
                        HStack(spacing: 8) {
                            filterChip("ALL", idx: 0)
                            filterChip("UNREAD", idx: 1)
                            filterChip("GROUPS", idx: 2)
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }

                    if filtered.isEmpty {
                        Spacer()
                        Text(groupsOnly ? "No group conversations yet" : "No conversations yet")
                            .font(.system(size: 14))
                            .foregroundColor(palette.textSecondary)
                        Spacer()
                    } else {
                        List {
                            ForEach(filtered) { conv in
                                NavigationLink(destination: ThreadView(conversation: conv)) {
                                    HStack(spacing: 12) {
                                        LuxuryAvatarView(name: conv.title, size: 48, isOnline: conv.isOnline, palette: palette)
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack {
                                                Text(conv.title)
                                                    .font(.system(size: 16, weight: .semibold))
                                                    .foregroundColor(palette.textPrimary)
                                                    .lineLimit(1)
                                                Spacer()
                                                Text(String(conv.lastMessageAt.prefix(10)))
                                                    .font(.system(size: 11).monospacedDigit())
                                                    .foregroundColor(palette.textSecondary)
                                            }
                                            HStack {
                                                Text(conv.lastMessage.isEmpty ? "Tap to chat" : conv.lastMessage)
                                                    .font(.system(size: 14))
                                                    .foregroundColor(palette.textSecondary)
                                                    .lineLimit(1)
                                                Spacer()
                                                if conv.unreadCount > 0 {
                                                    Text("\(conv.unreadCount)")
                                                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                                                        .foregroundColor(Color(hex: 0x0E0F13))
                                                        .padding(.horizontal, 7)
                                                        .padding(.vertical, 3)
                                                        .background(Capsule().fill(palette.gold))
                                                }
                                            }
                                        }
                                    }
                                    .padding(.vertical, 4)
                                }
                                .listRowBackground(palette.bg)
                                .listRowSeparatorTint(palette.hairline)
                            }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                        .refreshable { await store.refreshInbox() }
                    }
                }
            }
            .navigationTitle(groupsOnly ? "Groups" : "Chats")
        }
    }

    private func filterChip(_ title: String, idx: Int) -> some View {
        Button {
            filter = idx
        } label: {
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .tracking(0.8)
                .foregroundColor(filter == idx ? Color(hex: 0x0E0F13) : palette.textSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(filter == idx ? palette.gold : palette.card))
                .overlay(Capsule().stroke(palette.hairline, lineWidth: filter == idx ? 0 : 1))
        }
    }
}
