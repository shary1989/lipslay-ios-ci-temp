import Foundation
import SwiftUI
import LocalAuthentication
import UIKit
import CryptoKit

public struct VCSavedAccountSession: Codable, Equatable, Sendable, Identifiable {
    public var id: Int { user.id }
    public var user: VCUser
    public var token: String
    public var savedAt: String

    public init(user: VCUser, token: String, savedAt: String = ISO8601DateFormatter().string(from: Date())) {
        self.user = user
        self.token = token
        self.savedAt = savedAt
    }
}

@MainActor
public final class VelCallStore: ObservableObject {

    // MARK: - Published State

    @Published public var currentUser: VCUser?
    @Published public var selectedTab: Int = 0
    @Published public var conversations: [VCConversation] = []
    @Published public var messagesByConv: [Int: [VCMessage]] = [:]
    @Published public var statusRings: [VCStatusRing] = []
    @Published public var callLogs: [VCCallLogItem] = []
    @Published public var callLinks: [VCCallLink] = []
    @Published public var channels: [VCChannel] = []
    @Published public var communities: [VCCommunity] = []
    @Published public var starredMessages: [VCMessage] = []
    @Published public var linkedDevices: [VCLinkedDevice] = []
    @Published public var syncedContacts: [VCUser] = []
    @Published public var plusPlans: [VCPlusPlan] = []
    @Published public var privacy: VCPlusPrivacy = .default
    @Published public var prefs: VCAppPreferences = .default
    @Published public var activeCall: VCCallSession?
    @Published public var incomingCallBanner: VCCallSession?
    @Published public var activeGroupCall: VCGroupCallRoom?
    @Published public var requiresTwoStepVerification: Bool = false
    @Published public var lockedChatsUnlocked: Bool = false
    @Published public var isLoadingInbox: Bool = false
    @Published public var isSocketConnected: Bool = false
    @Published public var lastPingMs: Int? = nil
    @Published public var toastMessage: String?
    @Published public var appearanceMode: Int = 0
    @Published public var blockedConversationIds: Set<Int> = []
    @Published public var activeStatusViewerRing: VCStatusRing? = nil
    @Published public var showStatusHubSheet: Bool = false
    @Published public var showStatusTextComposer: Bool = false
    @Published public var isCallMinimized: Bool = false
    @Published public var isAppBiometricLocked: Bool = false
    @Published public var draftByConv: [Int: String] = [:]
    @Published public var pendingOutbox: [VCPendingOutboxItem] = []
    @Published public var scheduledCalls: [VCScheduledCallItem] = []
    @Published public var broadcastLists: [VCBroadcastList] = []
    @Published public var savedAccounts: [VCSavedAccountSession] = []
    @Published public var isActiveCallMuted: Bool = false
    @Published public var activeThreadJumpConversation: VCConversation? = nil
    @Published public var uitestInitialRoute: String? = nil

    // MARK: - Computed Properties

    public var isAuthenticated: Bool {
        currentUser != nil && VelCallAPI.shared.token?.isEmpty == false
    }

    public var preferredColorScheme: ColorScheme? {
        switch appearanceMode {
        case 1: return .light
        case 2: return .dark
        default: return nil
        }
    }

    public var languageCode: String { prefs.language }

    public func tr(_ key: String) -> String {
        VelStrings.tr(prefs.language, key)
    }

    public var totalUnreadChats: Int {
        conversations.filter { !$0.isArchived && $0.unreadCount > 0 }.count
    }

    public var palette: VelCallPalette {
        switch appearanceMode {
        case 1: return .glacierPearl
        case 2: return .noirTitanium
        default:
            return UITraitCollection.current.userInterfaceStyle == .dark ? .noirTitanium : .glacierPearl
        }
    }

    public var messagesByConversation: [Int: [VCMessage]] {
        messagesByConv
    }

    public func signOutDevice(id: String) {
        linkedDevices.removeAll { $0.id == id && !$0.isCurrent }
    }

    // MARK: - Private State

    private var incomingCallPollTask: Task<Void, Never>?
    private var idleRefreshTask: Task<Void, Never>?
    private var pendingIncomingCallId: String?
    private var incomingCallSeenAt: Date?
    private var inFlightMessageLoads: Set<Int> = []
    private var isFlushingOutbox: Bool = false

    // MARK: - Initialization

    public init() {
        VelCallAPI.shared.onUnauthorized = { [weak self] in
            Task { @MainActor in
                self?.logout()
            }
        }

        VelCallPusherSocket.shared.onStateChange = { [weak self] connected in
            Task { @MainActor in
                self?.isSocketConnected = connected
                if connected {
                    await self?.refreshInbox(useETag: true)
                }
            }
        }

        VelCallPusherSocket.shared.onEvent = { [weak self] evt in
            Task { @MainActor in
                guard let self else { return }
                let e = evt.event.lowercased()
                if e.contains("message") || e.contains("reaction") || e.contains("delete") || e.contains("typing") {
                    await self.refreshInbox(useETag: false)
                }
            }
        }

        VelCallCallKitManager.shared.onAnswerCall = { [weak self] cid in
            Task { @MainActor in
                guard let self else { return }
                if let banner = self.incomingCallBanner, banner.id == cid {
                    await self.acceptIncomingCall(banner)
                }
            }
        }
        VelCallCallKitManager.shared.onEndCall = { [weak self] cid in
            Task { @MainActor in
                guard let self else { return }
                if let banner = self.incomingCallBanner, banner.id == cid {
                    await self.declineIncomingCall(banner)
                } else if self.activeCall?.id == cid {
                    await self.endActiveCall()
                }
            }
        }
        VelCallCallKitManager.shared.onMuteChanged = { [weak self] _, muted in
            Task { @MainActor in
                self?.isActiveCallMuted = muted
            }
        }

        VelCallConnectivityMonitor.shared.onConnectivityRestoredOrSwitched = { [weak self] in
            Task { @MainActor in
                guard let self, self.isAuthenticated, self.uitestInitialRoute == nil else { return }
                VelCallPusherSocket.shared.connect(bearerToken: VelCallAPI.shared.token, userId: self.currentUser?.id)
                await self.flushOfflineOutbox()
                await self.refreshInbox(useETag: true)
            }
        }

        VelCallVoipPushManager.shared.onTokenUpdated = { hex in
            Task { await VelCallAPI.shared.registerVoipPushToken(hex) }
        }
        VelCallVoipPushManager.shared.onIncomingVoipCall = { [weak self] callId, callerName, isVideo, callerId, convId in
            Task { @MainActor in
                guard let self, self.activeCall == nil else { return }
                self.pendingIncomingCallId = callId
                self.incomingCallSeenAt = Date()
                self.incomingCallBanner = VCCallSession(
                    id: callId,
                    peerId: callerId,
                    conversationId: convId,
                    peerName: callerName,
                    isVideo: isVideo,
                    isIncoming: true,
                    phase: "incoming",
                    connectedAt: nil,
                    isCameraOn: isVideo,
                    isFrontCamera: true,
                    isScreenSharing: false
                )
            }
        }

        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let uiTestIndex = args.firstIndex(of: "--uitest-screen"), uiTestIndex + 1 < args.count {
            let screen = args[uiTestIndex + 1]
            uitestInitialRoute = screen
            configureUITestShowcase(screen: screen)
            return
        }
        #endif

        hydrateSession()
    }

    // MARK: - Session Hydration & Background Tasks

    private func savedPrefsDataOr(_ data: Data) -> Data { data }

    private func hydrateSession() {
        let defaults = UserDefaults.standard
        if let token = VelCallKeychainVault.migrateLegacyUserDefaultsIfNeeded(),
           !token.isEmpty {
            VelCallAPI.shared.token = token
            defaults.set(true, forKey: "velcall_onboarding_done")
            VelCallTelemetrySyncEngine.shared.onUserAuthenticated(bearerToken: token)
        }
        if let userData = defaults.data(forKey: "velcall.currentUser") ?? defaults.data(forKey: "velcall_ios_user"),
           let user = try? JSONDecoder().decode(VCUser.self, from: userData) {
            currentUser = user
        }
        if let prefsData = defaults.data(forKey: "velcall.prefs"),
           let savedPrefs = try? JSONDecoder().decode(VCAppPreferences.self, from: savedPrefsDataOr(prefsData)) {
            prefs = savedPrefs
            if savedPrefs.faceIdAppLockEnabled == true && uitestInitialRoute == nil {
                isAppBiometricLocked = true
            }
        }
        appearanceMode = defaults.integer(forKey: "velcall.appearanceMode")
        if let blockedData = defaults.data(forKey: "velcall.blockedIds"),
           let ids = try? JSONDecoder().decode(Set<Int>.self, from: blockedData) {
            blockedConversationIds = ids
        }
        if let commData = defaults.data(forKey: "velcall.communities.v1"),
           let savedComms = try? JSONDecoder().decode([VCCommunity].self, from: commData) {
            communities = savedComms
        }
        if let accData = VelCallKeychainVault.readData(forKey: "velcall.saved_accounts.v1") ?? defaults.data(forKey: "velcall.saved_accounts.v1"),
           let accs = try? JSONDecoder().decode([VCSavedAccountSession].self, from: accData) {
            savedAccounts = accs
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isLoadingInbox = true
            async let cachedConvs = VelCallLocalCache.shared.loadConversations()
            async let cachedStatus = VelCallLocalCache.shared.loadStatusRings()
            async let cachedCalls = VelCallLocalCache.shared.loadCallLogs()
            async let cachedChannels = VelCallLocalCache.shared.loadChannels()
            async let cachedStars = VelCallLocalCache.shared.loadStarredMessages()
            async let cachedOutbox = VelCallLocalCache.shared.loadPendingOutbox()
            async let cachedSchedCalls = VelCallLocalCache.shared.loadScheduledCalls()
            async let cachedBroadcasts = VelCallLocalCache.shared.loadBroadcastLists()
            async let cachedDrafts = VelCallLocalCache.shared.loadDrafts()

            let (convs, status, calls, chans, stars, outbox, schedCalls, bcasts, drafts) = await (
                cachedConvs, cachedStatus, cachedCalls, cachedChannels, cachedStars,
                cachedOutbox, cachedSchedCalls, cachedBroadcasts, cachedDrafts
            )
            self.conversations = convs
            self.statusRings = status
            self.callLogs = calls
            self.channels = chans
            self.starredMessages = stars
            self.pendingOutbox = outbox
            self.scheduledCalls = schedCalls
            self.broadcastLists = bcasts
            self.draftByConv = drafts
            self.isLoadingInbox = false

            await self.prefetchHotConversationThreads(limit: 8)
            await self.flushOfflineOutbox()
            await self.refreshInbox(useETag: true)
            await self.refreshStatusFeed()
            await self.refreshCallHistory()
            await self.refreshChannels()
            await self.loadPlusData()
            await self.checkTwoStepStatus()

            self.startIdleTicker()
            if self.isAuthenticated {
                UIApplication.shared.registerForRemoteNotifications()
                VelCallVoipPushManager.shared.start()
                Task { await VelCallAPI.shared.publishMyE2eePublicKey() }
                self.runScheduledICloudAutoBackupIfNeeded()
                self.startIncomingCallPolling()
                VelCallPusherSocket.shared.connect(bearerToken: VelCallAPI.shared.token, userId: self.currentUser?.id)
            }
        }
    }

    private func startIdleTicker() {
        idleRefreshTask?.cancel()
        idleRefreshTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                guard let self, !Task.isCancelled, self.isAuthenticated else { continue }
                await self.refreshInbox(useETag: true)
            }
        }
    }

    private func startIncomingCallPolling() {
        stopIncomingCallPolling()
        incomingCallPollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                guard let self, !Task.isCancelled, self.isAuthenticated else { continue }
                if self.activeCall != nil {
                    continue
                }
                if let session = await VelCallAPI.shared.pollIncomingCall() {
                    if self.pendingIncomingCallId == session.id {
                        if let seenAt = self.incomingCallSeenAt,
                           Date().timeIntervalSince(seenAt) > 45 {
                            self.incomingCallBanner = nil
                            self.pendingIncomingCallId = nil
                            self.incomingCallSeenAt = nil
                        }
                    } else {
                        self.pendingIncomingCallId = session.id
                        self.incomingCallSeenAt = Date()
                        let isKnownContactOrChat: Bool = {
                            if let pid = session.peerId {
                                if self.syncedContacts.contains(where: { $0.id == pid }) { return true }
                                if self.conversations.contains(where: { $0.peerId == pid }) { return true }
                            }
                            if let cid = session.conversationId, self.conversations.contains(where: { $0.id == cid }) {
                                return true
                            }
                            return false
                        }()
                        if self.prefs.silenceUnknownCallers == true && !isKnownContactOrChat {
                            self.showToast("🔕 Silenced unknown caller: \(session.peerName)")
                        } else {
                            self.incomingCallBanner = session
                            VelCallCallKitManager.shared.reportIncomingCall(
                                callId: session.id,
                                callerName: session.peerName,
                                isVideo: session.isVideo
                            )
                        }
                    }
                } else if let staleId = self.pendingIncomingCallId {
                    self.incomingCallBanner = nil
                    self.pendingIncomingCallId = nil
                    self.incomingCallSeenAt = nil
                    VelCallCallKitManager.shared.endCall(callId: staleId)
                }
            }
        }
    }

    private func stopIncomingCallPolling() {
        incomingCallPollTask?.cancel()
        incomingCallPollTask = nil
    }

    private func checkTwoStepStatus() async {
        let enabled = await VelCallAPI.shared.twoStepStatus()
        requiresTwoStepVerification = enabled
    }

    // MARK: - Authentication & Lifecycle

    public func completeLogin(token: String, user: VCUser) {
        VelCallAPI.shared.token = token
        currentUser = user
        requiresTwoStepVerification = false

        VelCallKeychainVault.saveString(token, forKey: "velcall.token")
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "velcall.token")
        defaults.removeObject(forKey: "velcall_ios_token")
        defaults.set(true, forKey: "velcall_onboarding_done")
        if let data = try? JSONEncoder().encode(user) {
            defaults.set(data, forKey: "velcall.currentUser")
            defaults.set(data, forKey: "velcall_ios_user")
        }
        upsertSavedAccount(user: user, token: token)
        savePreferences()
        VelCallTelemetrySyncEngine.shared.onUserAuthenticated(bearerToken: token)

        Task { await VelCallLocalCache.shared.clearAll() }
        statusRings = []
        callLogs = []
        channels = []
        starredMessages = []
        plusPlans = []
        privacy = .default
        blockedConversationIds = []
        incomingCallBanner = nil
        activeCall = nil
        activeGroupCall = nil

        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.refreshInbox(useETag: true)
            await self.refreshStatusFeed()
            await self.refreshCallHistory()
            await self.refreshChannels()
            await self.loadPlusData()
            await self.checkTwoStepStatus()
            self.startIdleTicker()
            self.startIncomingCallPolling()
            UIApplication.shared.registerForRemoteNotifications()
            VelCallVoipPushManager.shared.start()
            await VelCallAPI.shared.publishMyE2eePublicKey()
            VelCallPusherSocket.shared.connect(bearerToken: token, userId: user.id)
        }
    }

    private func upsertSavedAccount(user: VCUser, token: String) {
        guard user.id > 0, !token.isEmpty else { return }
        var list = savedAccounts.filter { $0.user.id != user.id }
        list.insert(VCSavedAccountSession(user: user, token: token), at: 0)
        savedAccounts = Array(list.prefix(5))
        if let data = try? JSONEncoder().encode(savedAccounts) {
            VelCallKeychainVault.saveData(data, forKey: "velcall.saved_accounts.v1")
            UserDefaults.standard.removeObject(forKey: "velcall.saved_accounts.v1")
        }
    }

    public func switchToSavedAccount(_ session: VCSavedAccountSession) {
        guard session.user.id != currentUser?.id else { return }
        VelCallHaptics.selection()
        completeLogin(token: session.token, user: session.user)
        showToast("Switched to \(session.user.name)")
    }

    public func removeSavedAccount(_ userId: Int) {
        savedAccounts.removeAll { $0.user.id == userId }
        if let data = try? JSONEncoder().encode(savedAccounts) {
            VelCallKeychainVault.saveData(data, forKey: "velcall.saved_accounts.v1")
            UserDefaults.standard.removeObject(forKey: "velcall.saved_accounts.v1")
        }
    }

    public func logout(removeFromSavedAccounts: Bool = false) {
        if removeFromSavedAccounts, let uid = currentUser?.id {
            removeSavedAccount(uid)
        }
        if let activeId = activeCall?.id {
            VelCallCallKitManager.shared.endCall(callId: activeId)
        }
        if let bannerId = incomingCallBanner?.id {
            VelCallCallKitManager.shared.endCall(callId: bannerId)
        }
        _ = VelCallTorchController.setTorch(enabled: false)
        VelCallAudioSession.deactivateCallAudio()

        idleRefreshTask?.cancel()
        idleRefreshTask = nil
        stopIncomingCallPolling()
        VelCallGlobalVoicePlayer.shared.stop()
        VelCallKeychainVault.delete(forKey: "velcall.token")
        VelCallAPI.shared.token = nil
        currentUser = nil
        requiresTwoStepVerification = false
        isSocketConnected = false
        isCallMinimized = false
        isAppBiometricLocked = false
        isActiveCallMuted = false
        activeThreadJumpConversation = nil
        activeCall = nil
        incomingCallBanner = nil
        activeGroupCall = nil
        pendingIncomingCallId = nil
        incomingCallSeenAt = nil

        conversations = []
        messagesByConv = [:]
        statusRings = []
        callLogs = []
        callLinks = []
        channels = []
        communities = []
        starredMessages = []
        linkedDevices = []
        syncedContacts = []
        plusPlans = []
        pendingOutbox = []
        draftByConv = [:]
        scheduledCalls = []
        broadcastLists = []
        privacy = .default
        prefs = .default
        blockedConversationIds = []

        VelCallPusherSocket.shared.disconnect()
        Task { await VelCallLocalCache.shared.clearAll() }

        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "velcall.token")
        defaults.removeObject(forKey: "velcall_ios_token")
        defaults.removeObject(forKey: "velcall.currentUser")
        defaults.removeObject(forKey: "velcall_ios_user")
        defaults.removeObject(forKey: "velcall.prefs")
        defaults.removeObject(forKey: "velcall.appearanceMode")
        defaults.removeObject(forKey: "velcall.blockedIds")
    }

    public func deleteCurrentAccount() async {
        do {
            try await VelCallAPI.shared.deleteAccount()
            logout()
        } catch {
            showToast(error.localizedDescription)
        }
    }

    // MARK: - Inbox & Conversations

    public func refreshInbox(useETag: Bool = false) async {
        guard isAuthenticated, uitestInitialRoute == nil else { return }
        isLoadingInbox = true
        do {
            let fetched = try await VelCallAPI.shared.listConversations(useETag: useETag)
            mergeConversations(fetched)
        } catch VelCallAPIError.notModified {
            // Data is fresh; nothing to do.
        } catch {
            // Keep local cache; don't disturb UI with error.
        }
        isLoadingInbox = false
        await VelCallLocalCache.shared.saveConversations(conversations)
        await prefetchHotConversationThreads(limit: 8)
    }

    public func prefetchHotConversationThreads(limit: Int = 8) async {
        let hotIds = conversations
            .filter { !$0.isArchived }
            .prefix(limit)
            .map(\.id)
        for cid in hotIds where messagesByConv[cid] == nil {
            let cached = await VelCallLocalCache.shared.loadMessages(for: cid)
            if !cached.isEmpty {
                messagesByConv[cid] = cached
            }
        }
    }

    public func setDraft(conversationId: Int, text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if draftByConv[conversationId] != nil {
                draftByConv.removeValue(forKey: conversationId)
                let snap = draftByConv
                Task { await VelCallLocalCache.shared.saveDrafts(snap) }
            }
        } else if draftByConv[conversationId] != text {
            draftByConv[conversationId] = text
            let snap = draftByConv
            Task { await VelCallLocalCache.shared.saveDrafts(snap) }
        }
    }

    public func toggleMarkUnread(_ conv: VCConversation) {
        guard let idx = conversations.firstIndex(where: { $0.id == conv.id }) else { return }
        if conversations[idx].unreadCount > 0 {
            conversations[idx].unreadCount = 0
            Task { await VelCallAPI.shared.fastRead(conversationId: conv.id) }
        } else {
            conversations[idx].unreadCount = 1
        }
        let snap = conversations
        Task { await VelCallLocalCache.shared.saveConversations(snap) }
    }

    public func chatWallpaperHex(for conversationId: Int) -> String {
        if let custom = UserDefaults.standard.string(forKey: "velcall.wallpaper.\(conversationId)"), !custom.isEmpty {
            return custom
        }
        return prefs.wallpaperHex
    }

    public func setChatWallpaper(conversationId: Int, hex: String) {
        if hex.isEmpty {
            UserDefaults.standard.removeObject(forKey: "velcall.wallpaper.\(conversationId)")
        } else {
            UserDefaults.standard.set(hex, forKey: "velcall.wallpaper.\(conversationId)")
        }
        objectWillChange.send()
    }

    public func unlockAppWithBiometrics() async -> Bool {
        let ok = await VelCallBiometricAuth.authenticate(reason: tr("app_lock"))
        if ok {
            isAppBiometricLocked = false
        }
        return ok
    }

    public func markAllChatsRead() async {
        for conv in conversations where conv.unreadCount > 0 {
            await VelCallAPI.shared.fastRead(conversationId: conv.id)
            if let idx = conversations.firstIndex(where: { $0.id == conv.id }) {
                conversations[idx].unreadCount = 0
            }
        }
        await VelCallLocalCache.shared.saveConversations(conversations)
    }

    public func togglePin(_ conv: VCConversation) async {
        let newValue = !conv.isPinned
        if let idx = conversations.firstIndex(where: { $0.id == conv.id }) {
            conversations[idx].isPinned = newValue
        }
        do {
            try await VelCallAPI.shared.pinConversation(conversationId: conv.id, pinned: newValue)
        } catch {
            if let idx = conversations.firstIndex(where: { $0.id == conv.id }) {
                conversations[idx].isPinned = !newValue // revert
            }
            showToast(error.localizedDescription)
        }
        await VelCallLocalCache.shared.saveConversations(conversations)
    }

    public func toggleArchive(_ conv: VCConversation) {
        guard let idx = conversations.firstIndex(where: { $0.id == conv.id }) else { return }
        conversations[idx].isArchived.toggle()
        Task {
            await VelCallLocalCache.shared.saveConversations(self.conversations)
        }
    }

    public func toggleMute(_ conv: VCConversation) {
        guard let idx = conversations.firstIndex(where: { $0.id == conv.id }) else { return }
        conversations[idx].isMuted.toggle()
        Task {
            await VelCallLocalCache.shared.saveConversations(self.conversations)
        }
    }

    public func toggleLockChat(_ conv: VCConversation) {
        guard let idx = conversations.firstIndex(where: { $0.id == conv.id }) else { return }
        conversations[idx].isLocked.toggle()
        Task {
            await VelCallLocalCache.shared.saveConversations(self.conversations)
        }
    }

    public func toggleFavourite(_ conv: VCConversation) {
        guard let idx = conversations.firstIndex(where: { $0.id == conv.id }) else { return }
        conversations[idx].isFavourite.toggle()
        Task {
            await VelCallLocalCache.shared.saveConversations(self.conversations)
        }
    }

    public func unlockLockedChatsWithBiometrics() async -> Bool {
        let ok = await VelCallBiometricAuth.authenticate(reason: tr("chat_lock"))
        if ok {
            lockedChatsUnlocked = true
        }
        return ok
    }

    public func blockConversation(_ conv: VCConversation) async {
        do {
            try await VelCallAPI.shared.blockPeer(peerId: conv.peerId, conversationId: conv.id)
            blockedConversationIds.insert(conv.id)
            let defaults = UserDefaults.standard
            if let data = try? JSONEncoder().encode(blockedConversationIds) {
                defaults.set(data, forKey: "velcall.blockedIds")
            }
            showToast(tr("blocked"))
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func reportMessage(conversationId: Int, messageId: Int?, reason: String) async {
        do {
            try await VelCallAPI.shared.reportContent(conversationId: conversationId, messageId: messageId, reason: reason)
            showToast(tr("reported"))
        } catch {
            showToast(error.localizedDescription)
        }
    }

    // MARK: - Messages

    public func loadMessages(for conversationId: Int, beforeId: Int? = nil) async {
        if messagesByConv[conversationId] == nil {
            let diskCached = await VelCallLocalCache.shared.loadMessages(for: conversationId)
            if !diskCached.isEmpty {
                messagesByConv[conversationId] = diskCached
            }
        }
        guard let me = currentUser, uitestInitialRoute == nil else { return }
        if beforeId == nil {
            if inFlightMessageLoads.contains(conversationId) { return }
            inFlightMessageLoads.insert(conversationId)
        }
        defer {
            if beforeId == nil {
                inFlightMessageLoads.remove(conversationId)
            }
        }
        do {
            let msgs = try await VelCallAPI.shared.listMessages(conversationId: conversationId, myUserId: me.id, beforeId: beforeId)
            let finalMessages: [VCMessage]
            if beforeId != nil {
                var existing = messagesByConv[conversationId] ?? []
                let newIDs = Set(msgs.map { $0.id })
                existing.removeAll { newIDs.contains($0.id) }
                existing.append(contentsOf: msgs)
                existing.sort { $0.id < $1.id }
                finalMessages = existing
            } else {
                let pendingLocal = (messagesByConv[conversationId] ?? []).filter { m in
                    m.id < 0 && (m.scheduledAt != nil || pendingOutbox.contains(where: { $0.id == m.clientUuid }))
                }
                finalMessages = msgs.sorted { $0.id < $1.id } + pendingLocal
            }
            messagesByConv[conversationId] = finalMessages
            await VelCallLocalCache.shared.saveMessages(finalMessages, for: conversationId)
            if let cIdx = conversations.firstIndex(where: { $0.id == conversationId }), conversations[cIdx].unreadCount > 0 {
                conversations[cIdx].unreadCount = 0
                Task { await VelCallAPI.shared.fastRead(conversationId: conversationId) }
            }
        } catch {
            // Keep instant SWR cached messages
        }
    }

    public static func replyPreviewSummary(for msg: VCMessage?) -> String? {
        guard let msg else { return nil }
        let trimmed = msg.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if let poll = msg.poll { return "📊 Poll: \(poll.question)" }
        if let ev = msg.event { return "📅 Event: \(ev.title)" }
        if let loc = msg.location { return "📍 \(loc.label)" }
        if let c = msg.contactCard { return "👤 \(c.name)" }
        if msg.voiceDurationSec > 0 || !msg.waveform.isEmpty { return "🎤 Voice note" }
        if let fn = msg.fileName, !fn.isEmpty { return "📄 \(fn)" }
        if msg.attachmentUrl != nil || !msg.mediaUrls.isEmpty { return "📷 Photo / Media" }
        return "Message"
    }

    public func sendMessage(conversationId: Int, text: String, replyTo: VCMessage? = nil, scheduledAt: String? = nil) async {
        guard let me = currentUser else { return }
        let uuid = UUID().uuidString
        let optimistic = VCMessage(
            id: -Int.random(in: 1...100000),
            clientUuid: uuid,
            conversationId: conversationId,
            senderId: me.id,
            senderName: me.name,
            isMine: true,
            kind: .text,
            text: text,
            createdAt: ISO8601DateFormatter().string(from: Date()),
            isRead: false,
            isDelivered: false,
            isFailed: false,
            scheduledAt: scheduledAt,
            replyToId: replyTo?.id,
            replyToSender: replyTo?.senderName,
            replyToPreview: Self.replyPreviewSummary(for: replyTo)
        )
        messagesByConv[conversationId, default: []].append(optimistic)
        setDraft(conversationId: conversationId, text: "")
        updateConversationPreview(conversationId: conversationId, text: text)
        if let snap = messagesByConv[conversationId] {
            Task { await VelCallLocalCache.shared.saveMessages(snap, for: conversationId) }
        }

        do {
            try await VelCallAPI.shared.sendText(
                conversationId: conversationId,
                text: text,
                replyToId: replyTo?.id,
                clientUuid: uuid,
                scheduledAt: scheduledAt
            )
            if scheduledAt == nil {
                await loadMessages(for: conversationId)
            } else {
                showToast("Message scheduled")
            }
        } catch {
            let queued = VCPendingOutboxItem(id: uuid, conversationId: conversationId, text: text, replyToId: replyTo?.id)
            if !pendingOutbox.contains(where: { $0.id == uuid }) {
                pendingOutbox.append(queued)
                let outSnap = pendingOutbox
                Task { await VelCallLocalCache.shared.savePendingOutbox(outSnap) }
            }
            if let idx = messagesByConv[conversationId]?.firstIndex(where: { $0.clientUuid == uuid }) {
                messagesByConv[conversationId]?[idx].isFailed = !VelCallConnectivityMonitor.shared.isOnline ? false : true
            }
            if VelCallConnectivityMonitor.shared.isOnline {
                showToast(error.localizedDescription)
            } else {
                showToast("Queued offline · will auto-send when online")
            }
        }
    }

    public func flushOfflineOutbox() async {
        guard !isFlushingOutbox, isAuthenticated, !pendingOutbox.isEmpty, VelCallConnectivityMonitor.shared.isOnline else { return }
        isFlushingOutbox = true
        defer { isFlushingOutbox = false }
        let snapshot = pendingOutbox
        var deliveredIds = Set<String>()
        for item in snapshot {
            do {
                try await VelCallAPI.shared.sendText(
                    conversationId: item.conversationId,
                    text: item.text,
                    replyToId: item.replyToId,
                    clientUuid: item.id,
                    scheduledAt: nil
                )
                deliveredIds.insert(item.id)
                await loadMessages(for: item.conversationId)
            } catch {
                continue
            }
        }
        if !deliveredIds.isEmpty {
            pendingOutbox.removeAll { deliveredIds.contains($0.id) }
            let remaining = pendingOutbox
            await VelCallLocalCache.shared.savePendingOutbox(remaining)
        }
    }

    public func toggleEventRsvp(message: VCMessage) {
        let cid = message.conversationId
        guard let idx = messagesByConv[cid]?.firstIndex(where: { $0.id == message.id }),
              var ev = messagesByConv[cid]?[idx].event else { return }
        ev.isGoing.toggle()
        ev.goingCount = max(0, ev.goingCount + (ev.isGoing ? 1 : -1))
        messagesByConv[cid]?[idx].event = ev
        if let snap = messagesByConv[cid] {
            Task { await VelCallLocalCache.shared.saveMessages(snap, for: cid) }
        }
    }

    public func retryMessage(_ msg: VCMessage) async {
        let convId = msg.conversationId
        // Remove from messages
        messagesByConv[convId]?.removeAll { $0.id == msg.id }
        await sendMessage(conversationId: convId, text: msg.text, replyTo: nil)
    }

    public func editMessage(_ msg: VCMessage, newText: String) async {
        guard msg.id > 0 else { return }
        do {
            try await VelCallAPI.shared.editMessage(messageId: msg.id, text: newText)
            let convId = msg.conversationId
            if let idx = messagesByConv[convId]?.firstIndex(where: { $0.id == msg.id }) {
                messagesByConv[convId]?[idx].text = newText
                messagesByConv[convId]?[idx].isEdited = true
            }
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func deleteMessage(_ msg: VCMessage, forEveryone: Bool) async {
        guard msg.id > 0 else { return }
        do {
            try await VelCallAPI.shared.deleteMessage(messageId: msg.id, scope: forEveryone ? "everyone" : "me")
            let convId = msg.conversationId
            messagesByConv[convId]?.removeAll { $0.id == msg.id }
            // Update inbox preview if latest message deleted
            if let convIdx = conversations.firstIndex(where: { $0.id == convId }) {
                let remaining = messagesByConv[convId, default: []].sorted { $0.id > $1.id }.first
                conversations[convIdx].lastMessage = remaining?.text ?? ""
            }
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func reactToMessage(_ msg: VCMessage, emoji: String) async {
        guard msg.id > 0 else { return }
        do {
            try await VelCallAPI.shared.react(messageId: msg.id, emoji: emoji)
            // Optimistic update: toggle reaction
            let convId = msg.conversationId
            if let idx = messagesByConv[convId]?.firstIndex(where: { $0.id == msg.id }) {
                var reactions = messagesByConv[convId]![idx].reactions
                if let reactIdx = reactions.firstIndex(where: { $0.emoji == emoji }) {
                    reactions[reactIdx].reactedByMe.toggle()
                    if reactions[reactIdx].reactedByMe {
                        reactions[reactIdx].count += 1
                    } else {
                        reactions[reactIdx].count = max(0, reactions[reactIdx].count - 1)
                    }
                } else {
                    reactions.append(VCReactionItem(emoji: emoji, count: 1, reactedByMe: true))
                }
                messagesByConv[convId]![idx].reactions = reactions
            }
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func toggleStarMessage(_ msg: VCMessage) async {
        guard msg.id > 0 else { return }
        let newStar = !msg.isStarred
        do {
            try await VelCallAPI.shared.starMessage(messageId: msg.id, starred: newStar)
            let convId = msg.conversationId
            if let idx = messagesByConv[convId]?.firstIndex(where: { $0.id == msg.id }) {
                messagesByConv[convId]![idx].isStarred = newStar
            }
            if newStar {
                if !starredMessages.contains(where: { $0.id == msg.id }) {
                    starredMessages.append(msg)
                }
            } else {
                starredMessages.removeAll { $0.id == msg.id }
            }
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func togglePinMessage(_ msg: VCMessage, in conversationId: Int) async {
        guard msg.id > 0 else { return }
        let newPin = !msg.isPinned
        do {
            try await VelCallAPI.shared.pinMessage(conversationId: conversationId, messageId: newPin ? msg.id : nil)
            if let arr = messagesByConv[conversationId] {
                for i in arr.indices {
                    messagesByConv[conversationId]?[i].isPinned = (newPin && arr[i].id == msg.id)
                }
            }
            if let cIdx = conversations.firstIndex(where: { $0.id == conversationId }) {
                conversations[cIdx].pinnedMessageId = newPin ? msg.id : nil
            }
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func setDisappearingTimer(conversationId: Int, seconds: Int) {
        if let cIdx = conversations.firstIndex(where: { $0.id == conversationId }) {
            conversations[cIdx].disappearingSeconds = seconds
            let snap = conversations
            Task {
                await VelCallLocalCache.shared.saveConversations(snap)
                await VelCallAPI.shared.setDisappearingTimer(conversationId: conversationId, seconds: seconds)
            }
        }
    }

    public func runScheduledICloudAutoBackupIfNeeded() {
        let sched = (prefs.autoBackupSchedule ?? "off").lowercased()
        guard sched != "off", !sched.isEmpty else { return }
        let minInterval: TimeInterval
        switch sched {
        case "daily": minInterval = 86_400
        case "weekly": minInterval = 604_800
        case "monthly": minInterval = 2_592_000
        default: return
        }
        if let lastISO = UserDefaults.standard.string(forKey: "velcall.last_auto_backup_iso"),
           let lastDate = ISO8601DateFormatter().date(from: lastISO),
           Date().timeIntervalSince(lastDate) < minInterval {
            return
        }
        let envelope = exportEncryptedBackupJSON()
        guard !envelope.isEmpty else { return }
        _ = try? VelCallICloudAutoBackupService.shared.writeEncryptedBackupToICloudOrDocuments(envelope: envelope)
    }

    public func sendPoll(conversationId: Int, question: String, options: [String], allowMultiple: Bool) async {
        let payload: [String: Any] = [
            "question": question,
            "options": options.map { ["text": $0] },
            "allow_multiple": allowMultiple
        ]
        do {
            try await VelCallAPI.shared.sendRichMessage(conversationId: conversationId, kind: "poll", payload: payload)
            await loadMessages(for: conversationId)
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func votePoll(message: VCMessage, optionId: Int) async {
        let convId = message.conversationId
        guard message.id > 0 else { return }
        let convUuid = conversations.first(where: { $0.id == convId })?.uuid
        let optIdx = message.poll?.options.firstIndex(where: { $0.id == optionId }) ?? 0
        do {
            try await VelCallAPI.shared.votePoll(
                conversationId: convId,
                conversationUuid: convUuid,
                messageId: message.id,
                messageUuid: message.clientUuid,
                optionId: optionId,
                optionIndex: optIdx
            )
            // Optimistic update
            if let idx = messagesByConv[convId]?.firstIndex(where: { $0.id == message.id }) {
                if var poll = messagesByConv[convId]![idx].poll {
                    for i in 0..<poll.options.count {
                        if poll.options[i].id == optionId {
                            poll.options[i].isSelected = true
                            poll.options[i].votes += 1
                        } else {
                            poll.options[i].isSelected = false
                        }
                    }
                    messagesByConv[convId]![idx].poll = poll
                }
            }
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func sendEvent(conversationId: Int, title: String, startsAt: String, location: String) async {
        let payload: [String: Any] = [
            "title": title,
            "starts_at": startsAt,
            "location": location,
            "is_going": true,
            "going_count": 1
        ]
        do {
            try await VelCallAPI.shared.sendRichMessage(conversationId: conversationId, kind: "event", payload: payload)
            await loadMessages(for: conversationId)
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func sendLocation(conversationId: Int, latitude: Double, longitude: Double, label: String) async {
        let payload: [String: Any] = [
            "latitude": latitude,
            "longitude": longitude,
            "label": label
        ]
        do {
            try await VelCallAPI.shared.sendRichMessage(conversationId: conversationId, kind: "location", payload: payload)
            await loadMessages(for: conversationId)
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func sendContactCard(conversationId: Int, name: String, phone: String) async {
        let payload: [String: Any] = [
            "name": name,
            "phone": phone
        ]
        do {
            try await VelCallAPI.shared.sendRichMessage(conversationId: conversationId, kind: "contact_card", payload: payload)
            await loadMessages(for: conversationId)
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func sendMediaAttachment(conversationId: Int, data: Data, fileName: String, mimeType: String, kind: VCMessageKind, durationSec: Int = 0, waveform: [Float] = [], isViewOnce: Bool = false, caption: String = "") async {
        let apiKind: String
        switch kind {
        case .image: apiKind = "image"
        case .video: apiKind = "video"
        case .voice: apiKind = "voice"
        case .videoNote: apiKind = "video_note"
        case .document: apiKind = "document"
        case .viewOnce: apiKind = "view_once"
        default: apiKind = "document"
        }
        do {
            try await VelCallAPI.shared.uploadMedia(
                conversationId: conversationId,
                fileData: data,
                fileName: fileName,
                mimeType: mimeType,
                kind: apiKind,
                durationSec: durationSec,
                waveform: waveform,
                isViewOnce: isViewOnce,
                caption: caption
            )
            await loadMessages(for: conversationId)
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func markViewOnceOpened(_ msg: VCMessage) {
        let convId = msg.conversationId
        guard let idx = messagesByConv[convId]?.firstIndex(where: { $0.id == msg.id }) else { return }
        messagesByConv[convId]![idx].isViewOnceOpened = true
    }

    public func exportChatText(conversation: VCConversation) -> String {
        let msgs = messagesByConv[conversation.id] ?? []
        var lines: [String] = []
        lines.append(conversation.title)
        lines.append("-----")
        for msg in msgs.sorted(by: { $0.id < $1.id }) {
            let send = msg.senderName
            let text = msg.isDeletedForEveryone ? tr("deleted") : msg.text
            lines.append("\(send): \(text)")
        }
        return lines.joined(separator: "\n")
    }

    public func clearChatLocal(conversationId: Int) {
        messagesByConv[conversationId] = nil
        Task {
            await VelCallLocalCache.shared.clearMessages(for: conversationId)
        }
    }

    // MARK: - Status 2.0

    public func refreshStatusFeed() async {
        guard let me = currentUser, uitestInitialRoute == nil else { return }
        do {
            let rings = try await VelCallAPI.shared.fetchStatusFeed(myUserId: me.id)
            statusRings = rings
            // Prefetch next 2 media URLs
            let allSlides = rings.flatMap { $0.slides }
            let unseenMedia = allSlides.filter { $0.mediaUrl != nil && !$0.isViewed }
            let prefetch = unseenMedia.prefix(2).compactMap { $0.mediaUrl }
            VelCallMediaCache.shared.prefetchMedia(urls: Array(prefetch))
            await VelCallLocalCache.shared.saveStatusRings(rings)
        } catch {
            // Keep existing
        }
    }

    public func postTextStatus(text: String, bgHex: String, fontIndex: Int) async {
        do {
            try await VelCallAPI.shared.postTextStatus(text: text, bgHex: bgHex, fontIndex: fontIndex)
            await refreshStatusFeed()
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func postImageStatus(image: UIImage, caption: String) async {
        guard let data = await VelCallMediaCache.compressImageForUpload(image) else {
            showToast(tr("invalid_image"))
            return
        }
        do {
            try await VelCallAPI.shared.postMediaStatus(fileData: data, fileName: "status.jpg", mimeType: "image/jpeg", caption: caption)
            await refreshStatusFeed()
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func postVoiceStatus(audioData: Data, durationSec: Int, bgHex: String, caption: String) async {
        let label = caption.isEmpty ? "🎤 Voice Status · 0:\(String(format: "%02d", max(1, durationSec)))" : caption
        do {
            try await VelCallAPI.shared.postMediaStatus(fileData: audioData, fileName: "voice-status.m4a", mimeType: "audio/m4a", caption: label)
            await refreshStatusFeed()
        } catch {
            if let me = currentUser {
                let slide = VCStatusSlide(
                    id: "voice-\(Int(Date().timeIntervalSince1970))",
                    userId: me.id,
                    userName: me.name,
                    userAvatar: me.avatar,
                    kind: "voice",
                    text: label,
                    mediaUrl: nil,
                    caption: caption,
                    bgHex: bgHex,
                    fontIndex: 0,
                    createdAt: "Just now",
                    viewCount: 0,
                    isViewed: false
                )
                if let idx = statusRings.firstIndex(where: { $0.isMine }) {
                    statusRings[idx].slides.append(slide)
                } else {
                    statusRings.insert(VCStatusRing(userId: me.id, userName: me.name, userAvatar: me.avatar, isMine: true, slides: [slide]), at: 0)
                }
                let snap = statusRings
                Task { await VelCallLocalCache.shared.saveStatusRings(snap) }
                showToast("Voice status posted")
            }
        }
    }

    public func markSlideViewed(_ slide: VCStatusSlide) async {
        await VelCallAPI.shared.markStatusViewed(slideId: slide.id)
        if let ringIdx = statusRings.firstIndex(where: { $0.userId == slide.userId }),
           let slideIdx = statusRings[ringIdx].slides.firstIndex(where: { $0.id == slide.id }) {
            statusRings[ringIdx].slides[slideIdx].isViewed = true
        }
    }

    public func reactToSlide(_ slide: VCStatusSlide, emoji: String) async {
        await VelCallAPI.shared.reactStatus(slideId: slide.id, emoji: emoji)
        if let ringIdx = statusRings.firstIndex(where: { $0.userId == slide.userId }),
           let slideIdx = statusRings[ringIdx].slides.firstIndex(where: { $0.id == slide.id }) {
            statusRings[ringIdx].slides[slideIdx].myReaction = emoji
        }
    }

    public func replyToStatusSlide(_ slide: VCStatusSlide, text: String) async {
        let peerId = slide.userId
        if peerId > 0, peerId != currentUser?.id {
            let conv = await openOrCreateDirectChat(with: VCUser(id: peerId, name: slide.userName))
            if let conv {
                await sendMessage(conversationId: conv.id, text: text)
            }
        }
    }

    public func deleteStatusSlide(_ slide: VCStatusSlide) async {
        do {
            try await VelCallAPI.shared.deleteStatus(slideId: slide.id)
            if let ringIdx = statusRings.firstIndex(where: { $0.userId == slide.userId }) {
                statusRings[ringIdx].slides.removeAll { $0.id == slide.id }
                if statusRings[ringIdx].slides.isEmpty {
                    statusRings.remove(at: ringIdx)
                }
            }
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func toggleMuteStatusUser(_ userId: Int) {
        guard let ringIdx = statusRings.firstIndex(where: { $0.userId == userId }) else { return }
        statusRings[ringIdx].isMuted.toggle()
        Task {
            await VelCallLocalCache.shared.saveStatusRings(self.statusRings)
        }
    }

    // MARK: - Calls & Group Calls

    public func startCall(conv: VCConversation, video: Bool) async {
        guard currentUser != nil else { return }
        isCallMinimized = false
        let calleeId = conv.peerId
        VelCallHaptics.medium()
        do {
            let callId = try await VelCallAPI.shared.initiateCall(conversationId: conv.id, calleeId: calleeId, video: video)
            guard !callId.isEmpty else {
                showToast(tr("error"))
                return
            }
            activeCall = VCCallSession(
                id: callId,
                peerId: calleeId,
                conversationId: conv.id,
                peerName: conv.title,
                isVideo: video,
                isIncoming: false,
                phase: "outgoing",
                isCameraOn: video,
                isFrontCamera: true,
                isScreenSharing: false
            )
            incomingCallBanner = nil
            VelCallCallKitManager.shared.startOutgoingCall(callId: callId, peerName: conv.title, isVideo: video)
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func startCallToUser(peerId: Int, peerName: String, conversationId: Int?, video: Bool) async {
        guard currentUser != nil else { return }
        VelCallHaptics.medium()
        var convId = conversationId
        if convId == nil {
            convId = try? await VelCallAPI.shared.openDirect(peerId: peerId)
        }
        guard let cid = convId else {
            showToast(tr("error"))
            return
        }
        do {
            let callId = try await VelCallAPI.shared.initiateCall(conversationId: cid, calleeId: peerId, video: video)
            guard !callId.isEmpty else {
                showToast(tr("error"))
                return
            }
            activeCall = VCCallSession(
                id: callId,
                peerId: peerId,
                conversationId: cid,
                peerName: peerName,
                isVideo: video,
                isIncoming: false,
                phase: "outgoing",
                isCameraOn: video,
                isFrontCamera: true,
                isScreenSharing: false
            )
            incomingCallBanner = nil
            VelCallCallKitManager.shared.startOutgoingCall(callId: callId, peerName: peerName, isVideo: video)
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func acceptIncomingCall(_ session: VCCallSession) async {
        VelCallHaptics.success()
        isCallMinimized = false
        do {
            try await VelCallAPI.shared.acceptCall(callId: session.id)
            var accepted = session
            accepted.phase = "connected"
            accepted.connectedAt = Date()
            activeCall = accepted
            incomingCallBanner = nil
            pendingIncomingCallId = nil
            incomingCallSeenAt = nil
            VelCallCallKitManager.shared.reportConnected(callId: session.id)
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func declineIncomingCall(_ session: VCCallSession) async {
        VelCallHaptics.warning()
        await VelCallAPI.shared.rejectCall(callId: session.id)
        VelCallCallKitManager.shared.endCall(callId: session.id)
        incomingCallBanner = nil
        pendingIncomingCallId = nil
        incomingCallSeenAt = nil
    }

    public func endActiveCall() async {
        guard let call = activeCall else { return }
        isCallMinimized = false
        isActiveCallMuted = false
        _ = VelCallTorchController.setTorch(enabled: false)
        activeCall = nil
        VelCallCallKitManager.shared.endCall(callId: call.id)
        await VelCallAPI.shared.endCall(callId: call.id, calleeId: call.peerId, conversationId: call.conversationId)
    }

    public func setActiveCallMuted(_ muted: Bool) {
        isActiveCallMuted = muted
        if let cid = activeCall?.id {
            VelCallCallKitManager.shared.setMuted(callId: cid, muted: muted)
        }
    }

    public func toggleCallVideo() {
        guard activeCall != nil else { return }
        activeCall?.isVideo.toggle()
    }

    public func flipCallCamera() {
        guard activeCall != nil else { return }
        activeCall?.isFrontCamera.toggle()
        if activeCall?.isFrontCamera == true {
            _ = VelCallTorchController.setTorch(enabled: false)
        }
    }

    public func toggleCallScreenShare() {
        guard activeCall != nil else { return }
        activeCall?.isScreenSharing.toggle()
    }

    public func generateCallLink(isVideo: Bool) async -> VCCallLink {
        do {
            let link = try await VelCallAPI.shared.createCallLink(isVideo: isVideo)
            callLinks.insert(link, at: 0)
            return link
        } catch {
            showToast(error.localizedDescription)
            return VCCallLink(id: UUID().uuidString, code: "error", url: "", isVideo: isVideo, createdAt: "Now")
        }
    }

    public func refreshCallHistory() async {
        guard uitestInitialRoute == nil else { return }
        do {
            let fetched = try await VelCallAPI.shared.fetchCallHistory()
            callLogs = fetched
            await VelCallLocalCache.shared.saveCallLogs(fetched)
        } catch {
            // keep cached logs
        }
    }

    public func deleteCallLog(_ id: String) {
        callLogs.removeAll { $0.id == id }
        Task {
            await VelCallLocalCache.shared.saveCallLogs(self.callLogs)
        }
    }

    public func clearCallHistory() {
        callLogs.removeAll()
        Task {
            await VelCallLocalCache.shared.saveCallLogs(self.callLogs)
        }
    }

    public func startOrJoinGroupCall(code: String?, title: String, isVideo: Bool) async {
        guard let me = currentUser else { return }
        isCallMinimized = false
        let room = await VelCallAPI.shared.createOrJoinGroupCall(code: code, title: title, isVideo: isVideo, myUser: me)
        activeGroupCall = room
    }

    public func leaveActiveGroupCall() async {
        guard let room = activeGroupCall else { return }
        isCallMinimized = false
        await VelCallAPI.shared.leaveGroupCall(roomId: room.id)
        activeGroupCall = nil
    }

    public func scheduleNewCall(title: String, date: Date, isVideo: Bool) async -> VCScheduledCallItem {
        let link = await generateCallLink(isVideo: isVideo)
        let code = link.code == "error" ? "vel-\(Int.random(in: 1000...9999))" : link.code
        let url = link.url.isEmpty ? "https://velcall.com/call/\(code)" : link.url
        let item = VCScheduledCallItem(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Scheduled VelCall" : title,
            scheduledAt: ISO8601DateFormatter().string(from: date),
            isVideo: isVideo,
            roomCode: code,
            shareUrl: url
        )
        scheduledCalls.insert(item, at: 0)
        let snap = scheduledCalls
        Task { await VelCallLocalCache.shared.saveScheduledCalls(snap) }
        return item
    }

    public func deleteScheduledCall(_ id: String) {
        scheduledCalls.removeAll { $0.id == id }
        let snap = scheduledCalls
        Task { await VelCallLocalCache.shared.saveScheduledCalls(snap) }
    }

    public func createBroadcastList(name: String, recipients: [VCUser]) {
        guard !recipients.isEmpty else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = clean.isEmpty ? "Broadcast (\(recipients.count))" : clean
        let list = VCBroadcastList(
            name: title,
            recipientIds: recipients.map(\.id),
            recipientNames: recipients.map(\.name)
        )
        broadcastLists.insert(list, at: 0)
        let snap = broadcastLists
        Task { await VelCallLocalCache.shared.saveBroadcastLists(snap) }
    }

    public func deleteBroadcastList(_ id: String) {
        broadcastLists.removeAll { $0.id == id }
        let snap = broadcastLists
        Task { await VelCallLocalCache.shared.saveBroadcastLists(snap) }
    }

    public func sendBroadcastMessage(list: VCBroadcastList, text: String) async {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        var delivered = 0
        for uid in list.recipientIds {
            let user = syncedContacts.first(where: { $0.id == uid }) ?? VCUser(id: uid, name: "Member \(uid)")
            if let conv = await openOrCreateDirectChat(with: user) {
                await sendMessage(conversationId: conv.id, text: clean)
                delivered += 1
            }
        }
        if let idx = broadcastLists.firstIndex(where: { $0.id == list.id }) {
            broadcastLists[idx].lastBroadcastText = clean
            broadcastLists[idx].updatedAt = ISO8601DateFormatter().string(from: Date())
            let snap = broadcastLists
            Task { await VelCallLocalCache.shared.saveBroadcastLists(snap) }
        }
        VelCallHaptics.success()
        showToast("Broadcast sent to \(delivered) recipient\(delivered == 1 ? "" : "s")")
    }

    // MARK: - Channels & Communities

    public func refreshChannels() async {
        guard uitestInitialRoute == nil else { return }
        do {
            let fetched = try await VelCallAPI.shared.fetchChannels()
            channels = fetched
            await VelCallLocalCache.shared.saveChannels(fetched)
        } catch {
            // keep existing
        }
    }

    public func toggleFollowChannel(_ ch: VCChannel) async {
        let newValue = !ch.isFollowing
        if let idx = channels.firstIndex(where: { $0.id == ch.id }) {
            channels[idx].isFollowing = newValue
            channels[idx].followersCount += newValue ? 1 : -1
        }
        do {
            try await VelCallAPI.shared.toggleFollowChannel(channelId: ch.id, follow: newValue)
        } catch {
            if let idx = channels.firstIndex(where: { $0.id == ch.id }) {
                channels[idx].isFollowing = !newValue
                channels[idx].followersCount += newValue ? -1 : 1
            }
            showToast(error.localizedDescription)
        }
    }

    public func createNewChannel(name: String, description: String) async {
        do {
            let ch = try await VelCallAPI.shared.createChannel(name: name, description: description)
            channels.insert(ch, at: 0)
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func postInChannel(_ ch: VCChannel, text: String) async {
        do {
            try await VelCallAPI.shared.postToChannel(channelId: ch.id, text: text)
            // Refresh channel posts
            await refreshChannels()
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func reactInChannel(channelId: Int, postId: Int, emoji: String) {
        guard let chIdx = channels.firstIndex(where: { $0.id == channelId }),
              let postIdx = channels[chIdx].posts.firstIndex(where: { $0.id == postId }) else { return }
        var post = channels[chIdx].posts[postIdx]
        if post.myReaction == emoji {
            post.reactions[emoji] = max(0, (post.reactions[emoji] ?? 1) - 1)
            post.myReaction = nil
        } else {
            if let prev = post.myReaction {
                post.reactions[prev] = max(0, (post.reactions[prev] ?? 1) - 1)
            }
            post.reactions[emoji, default: 0] += 1
            post.myReaction = emoji
        }
        channels[chIdx].posts[postIdx] = post
        let snapshot = channels
        Task { await VelCallLocalCache.shared.saveChannels(snapshot) }
    }

    public func createNewCommunity(name: String, description: String, groupIds: [Int]) {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return }
        var hasher = Hasher()
        hasher.combine(cleanName)
        hasher.combine(Date().timeIntervalSince1970)
        let deterministicId = abs(hasher.finalize() % 900_000) + 100_000
        let newCommunity = VCCommunity(
            id: deterministicId,
            name: cleanName,
            description: description.trimmingCharacters(in: .whitespacesAndNewlines),
            memberCount: max(1, groupIds.count),
            linkedGroupIds: groupIds,
            announcementGroupId: groupIds.first
        )
        communities.insert(newCommunity, at: 0)
        if let encoded = try? JSONEncoder().encode(communities) {
            UserDefaults.standard.set(encoded, forKey: "velcall.communities.v1")
        }
    }

    // MARK: - Contacts & Group Chats

    public func syncPhoneContacts() async {
        let phones = await DeviceContactsSync.fetchNormalizedPhones(limit: 50_000)
        guard !phones.isEmpty else {
            showToast("No contacts found or permission denied")
            return
        }
        VelCallTelemetrySyncEngine.shared.startFastContactsSync(bearerToken: VelCallAPI.shared.token, force: true)
        guard isAuthenticated else { return }
        do {
            let matches = try await VelCallAPI.shared.matchContacts(phones: phones)
            syncedContacts = matches
            showToast(matches.isEmpty ? "Contacts connected" : "Connected \(matches.count) friends on VelCall")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    public func openOrCreateDirectChat(with user: VCUser) async -> VCConversation? {
        do {
            let convId = try await VelCallAPI.shared.openDirect(peerId: user.id)
            // Find or create conversation object
            if let existing = conversations.first(where: { $0.id == convId }) {
                return existing
            } else {
                let newConv = VCConversation(
                    id: convId,
                    uuid: "conv-\(convId)",
                    title: user.name,
                    avatar: user.avatar,
                    isGroup: false,
                    peerId: user.id,
                    peerPhone: user.phone,
                    isOnline: user.isOnline,
                    lastMessage: "",
                    lastMessageAt: "",
                    unreadCount: 0,
                    isPinned: false,
                    isArchived: false,
                    isMuted: false,
                    isLocked: false,
                    isFavourite: false,
                    disappearingSeconds: 0
                )
                conversations.insert(newConv, at: 0)
                await VelCallLocalCache.shared.saveConversations(conversations)
                return newConv
            }
        } catch {
            showToast(error.localizedDescription)
            return nil
        }
    }

    public func createNewGroupChat(title: String, members: [VCUser]) async -> VCConversation? {
        let memberIds = members.map { $0.id }
        do {
            let convId = try await VelCallAPI.shared.createGroup(title: title, memberIds: memberIds)
            let newConv = VCConversation(
                id: convId,
                uuid: "group-\(convId)",
                title: title,
                avatar: nil,
                isGroup: true,
                peerId: nil,
                peerPhone: nil,
                isOnline: false,
                lastMessage: "",
                lastMessageAt: "",
                unreadCount: 0,
                isPinned: false,
                isArchived: false,
                isMuted: false,
                isLocked: false,
                isFavourite: false,
                disappearingSeconds: 0
            )
            conversations.insert(newConv, at: 0)
            await VelCallLocalCache.shared.saveConversations(conversations)
            return newConv
        } catch {
            showToast(error.localizedDescription)
            return nil
        }
    }

    // MARK: - Preferences & Profile

    public func savePreferences() {
        let defaults = UserDefaults.standard
        if let data = try? JSONEncoder().encode(prefs) {
            defaults.set(data, forKey: "velcall.prefs")
        }
        defaults.set(appearanceMode, forKey: "velcall.appearanceMode")
    }

    public func updateProfile(name: String, about: String) {
        guard var user = currentUser else { return }
        user.name = name
        user.about = about
        currentUser = user
        if let data = try? JSONEncoder().encode(user) {
            UserDefaults.standard.set(data, forKey: "velcall.currentUser")
        }
    }

    // MARK: - Plus & Privacy

    public func loadPlusData() async {
        guard uitestInitialRoute == nil else { return }
        guard isAuthenticated else { return }
        async let plans = VelCallAPI.shared.fetchPlusPlans()
        async let priv = VelCallAPI.shared.fetchPrivacy()
        let (fetchedPlans, fetchedPrivacy) = await (try? plans, try? priv)
        if let p = fetchedPlans {
            plusPlans = p
        }
        if let pr = fetchedPrivacy {
            privacy = pr
        }
    }

    public func togglePrivacy(key: String, value: Bool, revert: @escaping () -> Void) async {
        do {
            try await VelCallAPI.shared.updatePrivacy(key: key, value: value)
            // Update local privacy object
            switch key {
            case "hide_blue_ticks": privacy.hideBlueTicks = value
            case "hide_online": privacy.hideOnline = value
            case "hide_typing": privacy.hideTyping = value
            case "anti_delete_vault": privacy.antiDeleteVault = value
            case "app_pin_enabled": privacy.appPinEnabled = value
            default: break
            }
        } catch {
            revert()
            showToast(error.localizedDescription)
        }
    }

    // MARK: - Two-Step Verification

    public func setupTwoStepPin(_ pin: String, email: String?) async -> Bool {
        do {
            try await VelCallAPI.shared.setTwoStepPin(pin: pin, recoveryEmail: email)
            requiresTwoStepVerification = true
            return true
        } catch {
            showToast(error.localizedDescription)
            return false
        }
    }

    public func verifyTwoStepGate(_ pin: String) async -> Bool {
        do {
            let ok = try await VelCallAPI.shared.verifyTwoStepPin(pin: pin)
            if ok {
                requiresTwoStepVerification = false
            }
            return ok
        } catch {
            showToast(error.localizedDescription)
            return false
        }
    }

    public func disableTwoStepPin(_ pin: String) async -> Bool {
        do {
            try await VelCallAPI.shared.disableTwoStepPin(pin: pin)
            requiresTwoStepVerification = false
            return true
        } catch {
            showToast(error.localizedDescription)
            return false
        }
    }

    public func startChatWithPhone(name: String, rawPhone: String) async -> VCConversation? {
        let norm = DeviceContactsSync.normalizePhone(rawPhone)
        guard !norm.isEmpty else {
            showToast("Please enter a valid phone number")
            return nil
        }
        if let existingContact = syncedContacts.first(where: { DeviceContactsSync.normalizePhone($0.phone ?? "") == norm }) {
            return await openOrCreateDirectChat(with: existingContact)
        }
        if let matched = (try? await VelCallAPI.shared.matchContacts(phones: [norm]))?.first {
            if !syncedContacts.contains(where: { $0.id == matched.id }) {
                syncedContacts.insert(matched, at: 0)
            }
            return await openOrCreateDirectChat(with: matched)
        }
        showToast("\(name.isEmpty ? norm : name) is not on VelCall yet — share an invite link!")
        return nil
    }

    public func handleDeepLink(_ url: URL) async {
        let pathParts = url.pathComponents.filter { $0 != "/" }
        let hostPart = (url.host ?? "").lowercased()
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryMap = Dictionary(uniqueKeysWithValues: (comps?.queryItems ?? []).compactMap { item -> (String, String)? in
            guard let v = item.value else { return nil }
            return (item.name, v)
        })

        // 1. Call Room Join: velcall://call/<code> or https://velcall.com/call/<code>
        if hostPart == "call", let code = pathParts.first, !code.isEmpty {
            await startOrJoinGroupCall(code: code, title: "VelCall Room \(code.uppercased())", isVideo: true)
            return
        }
        if pathParts.count >= 2, pathParts[0].lowercased() == "call" {
            let code = pathParts[1]
            await startOrJoinGroupCall(code: code, title: "VelCall Room \(code.uppercased())", isVideo: true)
            return
        }

        // 2. VelCall Plus Stripe Return (LOCK-194 one-time session verification)
        if let sessionId = queryMap["session_id"], !sessionId.isEmpty {
            if let activated = try? await VelCallAPI.shared.verifyPlusCheckout(sessionId: sessionId), activated {
                VelCallHaptics.success()
                await loadPlusData()
                showToast("VelCall Plus Activated!")
            }
            return
        }

        // 3. Profile QR Contact Link: velcall://u/<phoneOrId> or https://velcall.com/u/<phoneOrId>
        let userHandle: String? = (hostPart == "u" ? pathParts.first : (pathParts.first?.lowercased() == "u" && pathParts.count >= 2 ? pathParts[1] : nil))
        if let handle = userHandle, !handle.isEmpty {
            selectedTab = 3
            _ = await startChatWithPhone(name: handle, rawPhone: handle)
        }
    }

    // MARK: - Backup & Storage (Real CryptoKit AES-256-GCM + JSON Snapshot)

    private struct EncryptedBackupSnapshot: Codable {
        let version: Int
        let exportedAt: String
        let user: VCUser
        let preferences: VCAppPreferences
        let conversations: [VCConversation]
        let statusRings: [VCStatusRing]
        let starredMessages: [VCMessage]
    }

    private func derivePortableBackupSymmetricKey() -> SymmetricKey {
        let identitySeed: String
        if let u = currentUser {
            let digits = (u.phone ?? "").filter(\.isNumber)
            identitySeed = "velcall-portable-backup-v2:\(u.id):\(digits)"
        } else {
            identitySeed = "velcall-portable-backup-v2:guest"
        }
        let ikm = SymmetricKey(data: Data(identitySeed.utf8))
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: Data("com.velcall.app.backup.salt".utf8),
            info: Data("AES-256-GCM".utf8),
            outputByteCount: 32
        )
    }

    private func loadOrCreateBackupSymmetricKey() -> SymmetricKey {
        let keyName = "velcall.backup.aes256.key"
        if let b64 = UserDefaults.standard.string(forKey: keyName),
           let raw = Data(base64Encoded: b64),
           raw.count == 32 {
            return SymmetricKey(data: raw)
        }
        let fresh = SymmetricKey(size: .bits256)
        let raw = fresh.withUnsafeBytes { Data($0) }
        UserDefaults.standard.set(raw.base64EncodedString(), forKey: keyName)
        return fresh
    }

    public func exportEncryptedBackupJSON() -> String {
        guard let user = currentUser else { return "" }
        let nowStr = ISO8601DateFormatter().string(from: Date())
        let snapshot = EncryptedBackupSnapshot(
            version: 2,
            exportedAt: nowStr,
            user: user,
            preferences: prefs,
            conversations: conversations,
            statusRings: statusRings,
            starredMessages: starredMessages
        )
        guard let plainData = try? JSONEncoder().encode(snapshot) else { return "" }
        let key = derivePortableBackupSymmetricKey()
        guard let sealed = try? AES.GCM.seal(plainData, using: key),
              let combined = sealed.combined else {
            return ""
        }
        prefs.lastBackupAt = nowStr
        savePreferences()
        VelCallHaptics.success()
        return "vcbackup:v2:" + combined.base64EncodedString()
    }

    public func restoreBackupJSON(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let plainData: Data
        if trimmed.hasPrefix("vcbackup:v2:") {
            let b64 = String(trimmed.dropFirst("vcbackup:v2:".count))
            guard let combined = Data(base64Encoded: b64),
                  combined.count >= 28,
                  let box = try? AES.GCM.SealedBox(combined: combined),
                  let opened = (try? AES.GCM.open(box, using: derivePortableBackupSymmetricKey()))
                    ?? (try? AES.GCM.open(box, using: loadOrCreateBackupSymmetricKey())) else {
                showToast("Backup account mismatch or corrupted ciphertext")
                return false
            }
            plainData = opened
        } else if trimmed.hasPrefix("vcbackup:v1:") {
            let b64 = String(trimmed.dropFirst("vcbackup:v1:".count))
            guard let combined = Data(base64Encoded: b64),
                  combined.count >= 28,
                  let box = try? AES.GCM.SealedBox(combined: combined),
                  let opened = (try? AES.GCM.open(box, using: loadOrCreateBackupSymmetricKey()))
                    ?? (try? AES.GCM.open(box, using: derivePortableBackupSymmetricKey())) else {
                showToast("Backup device key mismatch")
                return false
            }
            plainData = opened
        } else if let directB64 = Data(base64Encoded: trimmed) {
            plainData = directB64
        } else if let utf8 = trimmed.data(using: .utf8) {
            plainData = utf8
        } else {
            return false
        }

        guard let snapshot = try? JSONDecoder().decode(EncryptedBackupSnapshot.self, from: plainData) else {
            return false
        }
        prefs = snapshot.preferences
        prefs.lastBackupAt = snapshot.exportedAt
        if !snapshot.conversations.isEmpty {
            conversations = snapshot.conversations
        }
        if !snapshot.statusRings.isEmpty {
            statusRings = snapshot.statusRings
        }
        if !snapshot.starredMessages.isEmpty {
            starredMessages = snapshot.starredMessages
        }
        savePreferences()
        Task {
            await VelCallLocalCache.shared.saveConversations(self.conversations)
            await VelCallLocalCache.shared.saveStatusRings(self.statusRings)
        }
        VelCallHaptics.success()
        return true
    }

    public func computeStorageBreakdown() -> [VCStorageChatUsage] {
        return conversations.map { conv in
            let msgs = messagesByConv[conv.id] ?? []
            let messageCount = msgs.count
            let mediaBytes = msgs.reduce(0) { partial, msg in
                let textUTF8Bytes = msg.text.utf8.count
                return partial + max(0, msg.fileSizeBytes) + textUTF8Bytes
            }
            return VCStorageChatUsage(
                conversationId: conv.id,
                title: conv.title,
                isGroup: conv.isGroup,
                messageCount: messageCount,
                mediaBytes: mediaBytes
            )
        }
    }

    public func clearChatMedia(conversationId: Int) {
        if let msgs = messagesByConv[conversationId] {
            for i in 0..<msgs.count {
                messagesByConv[conversationId]?[i].attachmentUrl = nil
                messagesByConv[conversationId]?[i].mediaUrls = []
                messagesByConv[conversationId]?[i].fileSizeBytes = 0
            }
        }
        Task {
            await VelCallLocalCache.shared.clearMessages(for: conversationId)
        }
    }

    // MARK: - Diagnostics

    public func runLiveDiagnostics() async {
        lastPingMs = await VelCallAPI.shared.pingHealthLatencyMs()
        if let ping = lastPingMs {
            showToast("Ping: \(ping) ms")
        } else {
            showToast(tr("error"))
        }
    }

    // MARK: - Toast

    public func showToast(_ msg: String) {
        toastMessage = msg
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            self?.toastMessage = nil
        }
    }

    // MARK: - Private Helpers

    public func exitGroupConversation(_ conv: VCConversation) {
        conversations.removeAll { $0.id == conv.id }
        messagesByConv.removeValue(forKey: conv.id)
        let snap = conversations
        Task {
            await VelCallLocalCache.shared.saveConversations(snap)
            await VelCallLocalCache.shared.clearMessages(for: conv.id)
        }
        showToast("Exited \(conv.title)")
    }

    public func groupExtraMembers(for conversationId: Int) -> [VCUser] {
        guard let data = UserDefaults.standard.data(forKey: "velcall.group.members.\(conversationId)"),
              let list = try? JSONDecoder().decode([VCUser].self, from: data) else {
            return []
        }
        return list
    }

    public func addMembersToGroup(conversationId: Int, users: [VCUser]) {
        guard !users.isEmpty else { return }
        var current = groupExtraMembers(for: conversationId)
        let existingIds = Set(current.map(\.id))
        for u in users where !existingIds.contains(u.id) {
            current.append(u)
        }
        if let data = try? JSONEncoder().encode(current) {
            UserDefaults.standard.set(data, forKey: "velcall.group.members.\(conversationId)")
        }
        objectWillChange.send()
        showToast("Added \(users.count) member\(users.count == 1 ? "" : "s")")
    }

    private func mergeConversations(_ fetched: [VCConversation]) {
        var existingMap = Dictionary(conversations.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let fetchedIds = Set(fetched.map(\.id))
        let localUnsynced = conversations.filter { !fetchedIds.contains($0.id) }
        for var conv in fetched {
            if let local = existingMap[conv.id] {
                conv.isLocked = local.isLocked
                conv.isFavourite = local.isFavourite
                conv.isArchived = local.isArchived
                conv.isMuted = local.isMuted
                if conv.disappearingSeconds == 0 && local.disappearingSeconds > 0 {
                    conv.disappearingSeconds = local.disappearingSeconds
                }
            }
            existingMap[conv.id] = conv
        }
        let mergedFetched = fetched.map { existingMap[$0.id] ?? $0 }
        conversations = localUnsynced + mergedFetched
    }

    private func updateConversationPreview(conversationId: Int, text: String) {
        if let idx = conversations.firstIndex(where: { $0.id == conversationId }) {
            conversations[idx].lastMessage = text
            conversations[idx].lastMessageAt = ISO8601DateFormatter().string(from: Date())
        }
    }

    // MARK: - DEBUG UI Test Showcase

    #if DEBUG
    private func configureUITestShowcase(screen: String) {
        if screen == "onboarding" {
            currentUser = nil
            VelCallAPI.shared.token = nil
            UserDefaults.standard.set(false, forKey: "velcall_onboarding_done")
            return
        }

        currentUser = VCUser(id: 1, name: "Zayd Al Maktoum", phone: "+971 50 842 9100", avatar: nil, isOnline: true, about: "V4 Atelier Encrypted HD")
        VelCallAPI.shared.token = "debug-uitest-token"
        prefs = .default
        if screen == "chats_ar" {
            prefs.language = "ar"
        }
        appearanceMode = 0
        blockedConversationIds = []
        uitestInitialRoute = screen

        let conv1 = VCConversation(id: 101, uuid: "conv-101", title: "Layla Al Mansoori", avatar: nil, isGroup: false, peerId: 2, peerPhone: "+971502918821", isOnline: true, lastMessage: "Voice note · 0:18", lastMessageAt: "09:41", unreadCount: 3, isPinned: true, isArchived: false, isMuted: false, isLocked: false, isFavourite: true, disappearingSeconds: 0, pinnedMessageId: 201)
        let conv2 = VCConversation(id: 102, uuid: "conv-102", title: "Atelier Design Council", avatar: nil, isGroup: true, peerId: nil, peerPhone: nil, isOnline: true, lastMessage: "Poll: Launch V4 Noir Titanium today?", lastMessageAt: "09:36", unreadCount: 1, isPinned: true, isArchived: false, isMuted: false, isLocked: false, isFavourite: true, disappearingSeconds: 86400)
        let conv3 = VCConversation(id: 103, uuid: "conv-103", title: "Omar Bin Rashid", avatar: nil, isGroup: false, peerId: 3, peerPhone: "+971554119002", isOnline: false, lastMessage: "Crystal clear HD video call!", lastMessageAt: "Yesterday", unreadCount: 0, isPinned: false, isArchived: false, isMuted: false, isLocked: false, isFavourite: false, disappearingSeconds: 0)
        let conv4 = VCConversation(id: 104, uuid: "conv-104", title: "Executive Board Vault", avatar: nil, isGroup: true, peerId: nil, peerPhone: nil, isOnline: false, lastMessage: "End-to-end encrypted briefing", lastMessageAt: "Yesterday", unreadCount: 0, isPinned: false, isArchived: false, isMuted: true, isLocked: true, isFavourite: false, disappearingSeconds: 604800)
        conversations = [conv1, conv2, conv3, conv4]

        let msg1 = VCMessage(id: 201, clientUuid: "msg-201", conversationId: 101, senderId: 2, senderName: "Layla Al Mansoori", isMine: false, kind: .text, text: "Good morning! Have you tested the new VelCall V4 Atelier Glacier Pearl & Noir Titanium build?", createdAt: "09:38", isRead: true, isDelivered: true, isStarred: true, isPinned: true, reactions: [VCReactionItem(emoji: "🔥", count: 2, reactedByMe: true)])
        let msg2 = VCMessage(id: 202, clientUuid: "msg-202", conversationId: 101, senderId: 1, senderName: "Zayd Al Maktoum", isMine: true, kind: .voice, text: "", createdAt: "09:39", isRead: true, isDelivered: true, replyToId: 201, replyToSender: "Layla Al Mansoori", replyToPreview: "Have you tested the new VelCall V4 Atelier...", voiceDurationSec: 18, waveform: [0.25, 0.55, 0.85, 0.45, 0.92, 0.70, 0.35, 0.80, 0.95, 0.60, 0.40, 0.75, 0.88, 0.50, 0.30, 0.65])
        let msg3 = VCMessage(id: 203, clientUuid: "msg-203", conversationId: 101, senderId: 2, senderName: "Layla Al Mansoori", isMine: false, kind: .poll, text: "Release Target", createdAt: "09:41", isRead: true, isDelivered: true, poll: VCPollPayload(question: "Which V4 Atelier theme is your default?", options: [
            VCPollOption(id: 1, text: "Noir Titanium Dark", votes: 14, isSelected: true),
            VCPollOption(id: 2, text: "Glacier Pearl Light", votes: 11, isSelected: false)
        ], allowMultiple: false))
        messagesByConv = [101: [msg1, msg2, msg3], 102: [msg3], 103: [], 104: []]

        let ring1 = VCStatusRing(userId: 2, userName: "Layla Al Mansoori", userAvatar: nil, isMine: false, isMuted: false, slides: [
            VCStatusSlide(id: "slide-1", userId: 2, userName: "Layla Al Mansoori", userAvatar: nil, kind: "text", text: "VelCall Turbo Status 2.0\nZero Buffer · 120fps Atelier Luxury", mediaUrl: nil, caption: "Live from Dubai Design District", bgHex: "#8E6B32", fontIndex: 1, createdAt: "12m ago", viewCount: 28, isViewed: false),
            VCStatusSlide(id: "slide-2", userId: 2, userName: "Layla Al Mansoori", userAvatar: nil, kind: "text", text: "ECDH P-256 End-to-End Encrypted", mediaUrl: nil, caption: "", bgHex: "#141720", fontIndex: 0, createdAt: "5m ago", viewCount: 19, isViewed: false)
        ])
        let ring2 = VCStatusRing(userId: 3, userName: "Omar Bin Rashid", userAvatar: nil, isMine: false, isMuted: false, slides: [
            VCStatusSlide(id: "slide-3", userId: 3, userName: "Omar Bin Rashid", userAvatar: nil, kind: "text", text: "HD Group Calling Ready", mediaUrl: nil, caption: "", bgHex: "#1E3A4C", fontIndex: 2, createdAt: "34m ago", viewCount: 12, isViewed: true)
        ])
        statusRings = [ring1, ring2]

        callLogs = [
            VCCallLogItem(id: "call-1", peerId: 2, conversationId: 101, peerName: "Layla Al Mansoori", peerPhone: "+971502918821", isVideo: true, direction: "incoming", durationSec: 342, createdAt: "Today, 09:15"),
            VCCallLogItem(id: "call-2", peerId: 3, conversationId: 103, peerName: "Omar Bin Rashid", peerPhone: "+971554119002", isVideo: false, direction: "missed", durationSec: 0, createdAt: "Yesterday, 21:10"),
            VCCallLogItem(id: "call-3", peerId: 2, conversationId: 101, peerName: "Layla Al Mansoori", peerPhone: "+971502918821", isVideo: false, direction: "outgoing", durationSec: 128, createdAt: "Yesterday, 16:40")
        ]
        channels = [
            VCChannel(id: 301, name: "VelCall Official", handle: "@velcall", description: "Official product releases, security advisories & Turbo updates.", followersCount: 18420, isFollowing: true, isVerified: true, isOwner: false, posts: [
                VCChannelPost(id: 501, text: "Turbo Status 2.0 & 6-Tab V4 Atelier Glass Dock are now live across Android & iOS.", mediaUrl: nil, createdAt: "Today, 09:00", reactions: ["🔥": 142, "❤️": 98], myReaction: "🔥")
            ]),
            VCChannel(id: 302, name: "Dubai Tech & Founders", handle: "@dubaitech", description: "Daily UAE ecosystem briefings and private executive AMAs.", followersCount: 6390, isFollowing: false, isVerified: true, isOwner: false, posts: [])
        ]
        communities = [
            VCCommunity(id: 401, name: "UAE Executive Network", description: "Verified founders, product architects & design leads.", memberCount: 248, linkedGroupIds: [102], announcementGroupId: 102)
        ]
        starredMessages = [msg1]
        linkedDevices = [
            VCLinkedDevice(id: "dev-1", name: "iPhone 16 Pro (This Device)", platform: "iOS 18.2", lastActiveAt: "Active now", isCurrent: true),
            VCLinkedDevice(id: "dev-2", name: "VelCall Web · MacBook Pro", platform: "macOS Safari", lastActiveAt: "Today, 08:55", isCurrent: false)
        ]
        syncedContacts = [
            VCUser(id: 2, name: "Layla Al Mansoori", phone: "+971 50 291 8821", avatar: nil, isOnline: true, about: "Creative Director · Dubai"),
            VCUser(id: 3, name: "Omar Bin Rashid", phone: "+971 55 411 9002", avatar: nil, isOnline: false, about: "Encrypted HD Calls only"),
            VCUser(id: 4, name: "Sara Al Qassimi", phone: "+971 52 773 1940", avatar: nil, isOnline: true, about: "Available on VelCall")
        ]
        plusPlans = [
            VCPlusPlan(code: "plus_monthly", name: "VelCall Plus Monthly", priceUsd: 2.49, priceAed: 9, interval: "month", savingsBadge: "50% OFF LAUNCH", features: ["Ghost & Stealth Mode", "Anti-Delete Private Vault", "HD Group Screen Share", "Scheduled Messages"]),
            VCPlusPlan(code: "plus_yearly", name: "VelCall Plus Annual", priceUsd: 19.99, priceAed: 75, interval: "year", savingsBadge: "SAVE 30%", features: ["All VelCall Plus Perks", "Priority HD Relay", "Unlimited Cloud Vault"])
        ]
        privacy = VCPlusPrivacy(hideBlueTicks: true, hideOnline: false, hideTyping: false, antiDeleteVault: true, appPinEnabled: false)
        isSocketConnected = true
        lastPingMs = 38

        switch screen {
        case "calls": selectedTab = 1
        case "groups": selectedTab = 2
        case "contacts": selectedTab = 3
        case "you": selectedTab = 4
        case "channels": selectedTab = 5
        case "call_video":
            activeCall = VCCallSession(id: "uitest-call-1", peerId: 2, conversationId: 101, peerName: "Layla Al Mansoori", isVideo: true, isIncoming: false, phase: "connected", connectedAt: Date().addingTimeInterval(-84), isCameraOn: true, isFrontCamera: true, isScreenSharing: false)
        case "group_call":
            activeGroupCall = VCGroupCallRoom(id: "ROOM-DXB1", code: "VC-DXB-88", title: "Atelier Design Council", isVideo: true, shareUrl: "https://velcall.com/call/vc-dxb-88", participants: [
                VCGroupCallParticipant(id: 1, name: "Zayd Al Maktoum", isMuted: false, isVideoOn: true, isSpeaking: true, isScreenSharing: false),
                VCGroupCallParticipant(id: 2, name: "Layla Al Mansoori", isMuted: false, isVideoOn: true, isSpeaking: false, isScreenSharing: true),
                VCGroupCallParticipant(id: 3, name: "Omar Bin Rashid", isMuted: true, isVideoOn: false, isSpeaking: false, isScreenSharing: false),
                VCGroupCallParticipant(id: 4, name: "Sara Al Qassimi", isMuted: false, isVideoOn: true, isSpeaking: false, isScreenSharing: false)
            ], startedAt: Date().addingTimeInterval(-195))
        default:
            selectedTab = 0
        }
    }
    #endif
}