import Foundation
import SwiftUI

@MainActor
public final class VelCallStore: ObservableObject {
    @Published public var currentUser: VCUser?
    @Published public var conversations: [VCConversation] = []
    @Published public var messagesByConv: [Int: [VCMessage]] = [:]
    @Published public var syncedContacts: [VCUser] = []
    @Published public var plusPlans: [VCPlusPlan] = []
    @Published public var privacy: VCPlusPrivacy = .default
    @Published public var activeCall: VCCallSession?
    @Published public var toastMessage: String?
    @Published public var appearanceMode: Int = 0 // 0=System, 1=Glacier Pearl Light, 2=Noir Titanium Dark

    private let tokenKey = "velcall_ios_token"
    private let userKey = "velcall_ios_user"
    private let inboxCacheKey = "velcall_ios_inbox_cache"
    private let blockedConvsKey = "velcall_ios_blocked_convs"
    private var pollTask: Task<Void, Never>?
    @Published public var blockedConversationIds: Set<Int> = []

    public var isAuthenticated: Bool { currentUser != nil && !(VelCallAPI.shared.token ?? "").isEmpty }

    public var preferredColorScheme: ColorScheme? {
        switch appearanceMode {
        case 1: return .light
        case 2: return .dark
        default: return nil
        }
    }

    public init() {
        hydrateSession()
    }

    private func hydrateSession() {
        if let savedBlocked = UserDefaults.standard.array(forKey: blockedConvsKey) as? [Int] {
            self.blockedConversationIds = Set(savedBlocked)
        }
        if let tok = UserDefaults.standard.string(forKey: tokenKey), !tok.isEmpty,
           let uData = UserDefaults.standard.data(forKey: userKey),
           let user = try? JSONDecoder().decode(VCUser.self, from: uData) {
            VelCallAPI.shared.token = tok
            self.currentUser = user
            // 0ms instant inbox hydration from local cache
            if let cData = UserDefaults.standard.data(forKey: inboxCacheKey),
               let cached = try? JSONDecoder().decode([VCConversation].self, from: cData) {
                self.conversations = cached
            }
            startBackgroundSync()
        }
    }

    public func completeLogin(token: String, user: VCUser) {
        VelCallAPI.shared.token = token
        self.currentUser = user
        UserDefaults.standard.set(token, forKey: tokenKey)
        if let data = try? JSONEncoder().encode(user) {
            UserDefaults.standard.set(data, forKey: userKey)
        }
        startBackgroundSync()
    }

    public func logout() {
        pollTask?.cancel()
        VelCallAPI.shared.token = nil
        currentUser = nil
        conversations = []
        messagesByConv = [:]
        syncedContacts = []
        activeCall = nil
        UserDefaults.standard.removeObject(forKey: tokenKey)
        UserDefaults.standard.removeObject(forKey: userKey)
        UserDefaults.standard.removeObject(forKey: inboxCacheKey)
    }

    public func deleteCurrentAccount() async {
        await VelCallAPI.shared.deleteAccount()
        UserDefaults.standard.removeObject(forKey: blockedConvsKey)
        blockedConversationIds = []
        logout()
        showToast("Your VelCall account has been deleted")
    }

    public func blockConversation(_ conv: VCConversation) async {
        blockedConversationIds.insert(conv.id)
        UserDefaults.standard.set(Array(blockedConversationIds), forKey: blockedConvsKey)
        conversations.removeAll { $0.id == conv.id }
        await VelCallAPI.shared.blockPeer(peerId: conv.peerId, conversationId: conv.id)
        showToast("Blocked \(conv.title)")
    }

    public func reportMessage(conversationId: Int, messageId: Int?, reason: String = "Inappropriate content") async {
        await VelCallAPI.shared.reportContent(conversationId: conversationId, messageId: messageId, reason: reason)
        showToast("Report submitted to VelCall Trust & Safety")
    }

    public func completeReviewerDemoSession() {
        let demoUser = VCUser(id: 900101, name: "VelCall Review", phone: "+971500000101", avatar: nil, isOnline: true)
        VelCallAPI.shared.token = "velcall_review_demo_session"
        currentUser = demoUser
        conversations = [
            VCConversation(
                id: 701,
                title: "Layla Al-Mansoor",
                isGroup: false,
                peerId: 900102,
                peerPhone: "+971501112233",
                isOnline: true,
                lastMessage: "Welcome to VelCall encrypted HD messaging.",
                lastMessageAt: "2026-12-22 09:41",
                unreadCount: 1,
                isPinned: true
            ),
            VCConversation(
                id: 702,
                title: "Atelier Executive Team",
                isGroup: true,
                peerId: nil,
                peerPhone: nil,
                isOnline: true,
                lastMessage: "Studio audio check passed across all regions.",
                lastMessageAt: "2026-12-22 09:30",
                unreadCount: 0,
                isPinned: false
            )
        ]
        messagesByConv[701] = [
            VCMessage(
                id: 5001,
                conversationId: 701,
                senderId: 900102,
                isMine: false,
                text: "Welcome to VelCall encrypted HD messaging.",
                attachmentUrl: nil,
                createdAt: "2026-12-22 09:40",
                isRead: true
            ),
            VCMessage(
                id: 5002,
                conversationId: 701,
                senderId: 900101,
                isMine: true,
                text: "ECDH P-256 end-to-end encryption verified.",
                attachmentUrl: nil,
                createdAt: "2026-12-22 09:41",
                isRead: true
            )
        ]
        messagesByConv[702] = [
            VCMessage(
                id: 5003,
                conversationId: 702,
                senderId: 900103,
                isMine: false,
                text: "Studio audio check passed across all regions.",
                attachmentUrl: nil,
                createdAt: "2026-12-22 09:30",
                isRead: true
            )
        ]
    }

    public func startBackgroundSync() {
        pollTask?.cancel()
        pollTask = Task {
            await refreshInbox()
            await loadPlusData()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard !Task.isCancelled, isAuthenticated else { break }
                if activeCall == nil, let incoming = await VelCallAPI.shared.pollIncomingCall() {
                    activeCall = incoming
                }
            }
        }
    }

    public func refreshInbox() async {
        guard VelCallAPI.shared.token != "velcall_review_demo_session" else { return }
        do {
            let list = try await VelCallAPI.shared.listConversations()
            self.conversations = list.filter { !blockedConversationIds.contains($0.id) }
            if let data = try? JSONEncoder().encode(self.conversations) {
                UserDefaults.standard.set(data, forKey: inboxCacheKey)
            }
        } catch {
            // Keep cached inbox visible
        }
    }

    public func loadMessages(for conversationId: Int) async {
        guard VelCallAPI.shared.token != "velcall_review_demo_session" else { return }
        guard let uid = currentUser?.id else { return }
        do {
            let list = try await VelCallAPI.shared.listMessages(conversationId: conversationId, myUserId: uid)
            messagesByConv[conversationId] = list
            await VelCallAPI.shared.fastRead(conversationId: conversationId, suppress: privacy.hideBlueTicks)
        } catch {}
    }

    public func sendMessage(conversationId: Int, text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let uid = currentUser?.id else { return }
        let temp = VCMessage(
            id: -Int.random(in: 1...999_999),
            conversationId: conversationId,
            senderId: uid,
            isMine: true,
            text: trimmed,
            attachmentUrl: nil,
            createdAt: "Now",
            isRead: false
        )
        messagesByConv[conversationId, default: []].append(temp)
        if VelCallAPI.shared.token == "velcall_review_demo_session" { return }
        do {
            try await VelCallAPI.shared.sendText(conversationId: conversationId, text: trimmed)
            await loadMessages(for: conversationId)
            await refreshInbox()
        } catch {
            showToast("Could not send message")
        }
    }

    public func syncPhoneContacts() async {
        let phones = await DeviceContactsSync.fetchNormalizedPhones()
        guard !phones.isEmpty else {
            showToast("No contacts found or permission denied")
            return
        }
        do {
            let matched = try await VelCallAPI.shared.matchContacts(phones: phones)
            syncedContacts = matched
            showToast(matched.isEmpty ? "No contacts on VelCall yet" : "Found \(matched.count) contacts on VelCall")
        } catch {
            showToast("Could not sync contacts right now")
        }
    }

    public func startCall(conv: VCConversation, video: Bool) async {
        activeCall = VCCallSession(id: "pending", peerName: conv.title, isVideo: video, isIncoming: false, phase: "calling")
        do {
            let cid = try await VelCallAPI.shared.initiateCall(conversationId: conv.id, calleeId: conv.peerId, video: video)
            if !cid.isEmpty {
                activeCall = VCCallSession(id: cid, peerName: conv.title, isVideo: video, isIncoming: false, phase: "ringing")
            }
        } catch {
            activeCall = nil
            showToast("Unable to start call")
        }
    }

    public func acceptActiveCall() async {
        guard let call = activeCall else { return }
        do {
            try await VelCallAPI.shared.acceptCall(callId: call.id)
            activeCall?.phase = "connected"
        } catch {
            showToast("Could not accept call")
        }
    }

    public func endActiveCall() async {
        guard let call = activeCall else { return }
        activeCall = nil
        if call.isIncoming && call.phase == "incoming" {
            await VelCallAPI.shared.rejectCall(callId: call.id)
        } else if call.id != "pending" {
            await VelCallAPI.shared.endCall(callId: call.id)
        }
    }

    public func loadPlusData() async {
        if let plans = try? await VelCallAPI.shared.fetchPlusPlans(), !plans.isEmpty {
            plusPlans = plans
        }
        if let priv = try? await VelCallAPI.shared.fetchPrivacy() {
            privacy = priv
        }
    }

    public func togglePrivacy(key: String, value: Bool, revert: @escaping () -> Void) async {
        do {
            try await VelCallAPI.shared.updatePrivacy(key: key, value: value)
            showToast("Saved to VelCall Cloud")
        } catch {
            revert()
            showToast(error.localizedDescription)
        }
    }

    public func showToast(_ msg: String) {
        toastMessage = msg
        Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if toastMessage == msg { toastMessage = nil }
        }
    }
}
