import SwiftUI
import UIKit

public struct ThreadView: View {
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    public let conversation: VCConversation
    @State private var draft = ""
    @State private var showBlockConfirm = false

    private var palette: VelCallPalette { .forScheme(scheme) }
    private var messages: [VCMessage] { store.messagesByConv[conversation.id] ?? [] }

    public var body: some View {
        ZStack {
            palette.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            HStack(spacing: 5) {
                                Image(systemName: "lock.fill").font(.system(size: 10))
                                Text("VERIFIED END-TO-END · ECDH P-256")
                                    .font(.system(size: 10, weight: .semibold))
                                    .tracking(0.8)
                            }
                            .foregroundColor(palette.gold)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(palette.card))
                            .overlay(Capsule().stroke(palette.hairline, lineWidth: 1))
                            .padding(.vertical, 8)

                            ForEach(Array(messages.enumerated()), id: \.element.id) { idx, msg in
                                let prevMine = idx > 0 ? messages[idx - 1].isMine : nil
                                let grouped = prevMine == msg.isMine
                                HStack {
                                    if msg.isMine { Spacer(minLength: 48) }
                                    VStack(alignment: .trailing, spacing: 3) {
                                        Text(msg.text.isEmpty ? (msg.attachmentUrl ?? "Attachment") : msg.text)
                                            .font(.system(size: 15))
                                            .foregroundColor(msg.isMine ? palette.textOnOut : palette.textPrimary)
                                        HStack(spacing: 4) {
                                            Text(String(msg.createdAt.suffix(5)))
                                                .font(.system(size: 10).monospacedDigit())
                                                .foregroundColor(msg.isMine ? palette.textOnOut.opacity(0.65) : palette.textSecondary)
                                            if msg.isMine {
                                                Image(systemName: msg.isRead ? "checkmark.circle.fill" : "checkmark")
                                                    .font(.system(size: 10))
                                                    .foregroundColor(palette.gold)
                                            }
                                        }
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 10)
                                    .background(
                                        AtelierBubbleShape(isMine: msg.isMine, isGrouped: grouped)
                                            .fill(msg.isMine ? palette.bubbleOut : palette.bubbleIn)
                                    )
                                    .overlay(
                                        AtelierBubbleShape(isMine: msg.isMine, isGrouped: grouped)
                                            .stroke(msg.isMine ? palette.bubbleOutBorder : palette.hairline, lineWidth: 1)
                                    )
                                    .contextMenu {
                                        Button("Copy") { UIPasteboard.general.string = msg.text }
                                        Button("React 👍") {
                                            Task { try? await VelCallAPI.shared.react(messageId: msg.id, emoji: "👍") }
                                        }
                                        if !msg.isMine {
                                            Button("Report Message", role: .destructive) {
                                                Task { await store.reportMessage(conversationId: conversation.id, messageId: msg.id) }
                                            }
                                        }
                                        if msg.isMine && msg.id > 0 {
                                            Button("Delete", role: .destructive) {
                                                Task {
                                                    try? await VelCallAPI.shared.deleteMessage(messageId: msg.id)
                                                    await store.loadMessages(for: conversation.id)
                                                }
                                            }
                                        }
                                    }
                                    if !msg.isMine { Spacer(minLength: 48) }
                                }
                                .id(msg.id)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 12)
                    }
                    .onChange(of: messages.count) { _ in
                        if let lastId = messages.last?.id {
                            withAnimation { proxy.scrollTo(lastId, anchor: .bottom) }
                        }
                    }
                }

                // Floating Pill Composer
                HStack(spacing: 10) {
                    TextField("Message \(conversation.title)…", text: $draft)
                        .font(.system(size: 14))
                        .padding(.leading, 14)
                    Button {
                        let text = draft
                        draft = ""
                        Task { await store.sendMessage(conversationId: conversation.id, text: text) }
                    } label: {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(palette.gold)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(palette.bubbleOut))
                            .overlay(Circle().stroke(palette.gold, lineWidth: 1))
                    }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .padding(4)
                }
                .background(Capsule().fill(palette.card))
                .overlay(Capsule().stroke(palette.hairline, lineWidth: 1))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
        .navigationTitle(conversation.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if !conversation.isGroup {
                    Button {
                        Task { await store.startCall(conv: conversation, video: true) }
                    } label: {
                        Image(systemName: "video").foregroundColor(palette.textPrimary)
                    }
                    Button {
                        Task { await store.startCall(conv: conversation, video: false) }
                    } label: {
                        Image(systemName: "phone").foregroundColor(palette.textPrimary)
                    }
                }
                Menu {
                    Button("Report Conversation", role: .destructive) {
                        Task { await store.reportMessage(conversationId: conversation.id, messageId: nil) }
                    }
                    Button("Block \(conversation.title)", role: .destructive) {
                        showBlockConfirm = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").foregroundColor(palette.textPrimary)
                }
            }
        }
        .alert("Block \(conversation.title)?", isPresented: $showBlockConfirm) {
            Button("Block User", role: .destructive) {
                Task {
                    await store.blockConversation(conversation)
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Blocked contacts will no longer be able to message or call you on VelCall.")
        }
        .task { await store.loadMessages(for: conversation.id) }
    }
}
