import Foundation
import Combine
import Network

/// Native Pusher v7 / Soketi WebSocket client powered by `URLSessionWebSocketTask`
/// (1:1 protocol parity with `:core-chat` `RealtimeClient.kt` & `RealtimeChatManager.kt`).
///
/// Subscribes to:
///  - `private-chat.user.{id}` & `private-App.Models.User.{id}`
///  - `private-chat.conversation.{id}` & `private-messenger.conversation.{uuid}`
///  - `presence-messenger.global` (live online user IDs — zero hardcoded green dots)
///  - `private-wallet.user.{id}` (`WalletBalanceUpdated`)
///  - `private-order.{id}` & `private-tracking.order.{id}` (live provider/rider tracking)
@MainActor
final class RealtimeChatClient: NSObject, ObservableObject {
    static let shared = RealtimeChatClient()

    struct SocketConfig: Equatable {
        let key: String
        let host: String
        let port: Int
        let useTLS: Bool
        let authEndpoint: String

        static var `default`: SocketConfig {
            SocketConfig(
                key: AppConfig.pusherAppKey,
                host: AppConfig.pusherHost,
                port: AppConfig.pusherPort,
                useTLS: AppConfig.pusherUseTLS,
                authEndpoint: AppConfig.pusherAuthEndpoint
            )
        }
    }

    struct RealtimeEnvelope {
        let channel: String
        let event: String
        let payload: LipslayJSON
    }

    @Published private(set) var isConnected = false
    @Published private(set) var onlineUserIds: Set<Int> = []
    @Published var unreadInboxCount: Int = 0

    /// Broadcast subjects for decoupled SwiftUI / ViewModel listeners.
    let inboxMessageSubject = PassthroughSubject<LipslayJSON, Never>()
    let messageDeletedSubject = PassthroughSubject<LipslayJSON, Never>()
    let conversationEventSubject = PassthroughSubject<RealtimeEnvelope, Never>()
    let callSignalSubject = PassthroughSubject<LipslayJSON, Never>()
    let callRingingSubject = PassthroughSubject<LipslayJSON, Never>()
    let callEndedSubject = PassthroughSubject<LipslayJSON, Never>()
    let walletBalanceSubject = PassthroughSubject<LipslayJSON, Never>()
    let orderTrackingSubject = PassthroughSubject<RealtimeEnvelope, Never>()

    private var urlSession: URLSession?
    private var webSocketTask: URLSessionWebSocketTask?
    private var socketId: String?
    private var activeConfig: SocketConfig = .default
    private var subscribedChannels: Set<String> = []
    private var authorizedChannels: Set<String> = []
    private var intentionalDisconnect = false
    private var reconnectTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var authCancellable: AnyCancellable?
    private let pathMonitor = NWPathMonitor()
    private let pathMonitorQueue = DispatchQueue(label: "com.lipslay.customer.netmonitor")
    private var lastPathSatisfied = false
    private var connectedUserId: Int = 0
    private var hasFetchedRemoteConfig = false
    private var recentEventKeys: Set<String> = []
    private var recentEventKeysOrder: [String] = []

    private override init() {
        super.init()
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        urlSession = URLSession(configuration: cfg)

        authCancellable = SessionStore.shared.$token
            .receive(on: DispatchQueue.main)
            .sink { [weak self] token in
                guard let self else { return }
                let clean = (token ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if clean.isEmpty {
                    self.unreadInboxCount = 0
                    self.disconnect()
                } else if ApiClient.isAppInForeground {
                    self.ensureConnected()
                }
            }

        pathMonitor.pathUpdateHandler = { [weak self] path in
            let satisfied = (path.status == .satisfied)
            Task { @MainActor [weak self] in
                guard let self else { return }
                if satisfied && !self.lastPathSatisfied {
                    AppEnvironment.shared.api.warmConnectionPool()
                    self.forceReconnectIfDisconnected()
                }
                self.lastPathSatisfied = satisfied
            }
        }
        pathMonitor.start(queue: pathMonitorQueue)
        AppEnvironment.shared.api.warmConnectionPool()
    }

    func forceReconnectIfDisconnected() {
        guard !intentionalDisconnect,
              ApiClient.isAppInForeground,
              SessionStore.shared.isLoggedIn else { return }
        if webSocketTask == nil || !isConnected {
            openWebSocket()
        }
    }

    func isUserOnline(_ userId: Int) -> Bool {
        guard userId > 0 else { return false }
        return onlineUserIds.contains(userId)
    }

    func handleForegroundTransition(isForeground: Bool) {
        if isForeground {
            if SessionStore.shared.isLoggedIn {
                ensureConnected()
            }
        } else {
            // Foreground-gated realtime: avoid zombie background sockets when CallKit isn't active
            if CallCenter.shared.activeSession == nil && CallCenter.shared.incomingSession == nil {
                disconnectSocketOnly()
            }
        }
    }

    func ensureConnected() {
        guard SessionStore.shared.isLoggedIn else { return }
        let uid = SessionStore.shared.userId
        if uid > 0 && connectedUserId != uid {
            subscribedChannels = subscribedChannels.filter {
                !$0.hasPrefix("private-chat.user.")
                    && !$0.hasPrefix("private-App.Models.User.")
                    && !$0.hasPrefix("private-wallet.user.")
            }
            authorizedChannels.removeAll()
            connectedUserId = uid
        }
        if uid > 0 {
            subscribedChannels.insert("private-chat.user.\(uid)")
            subscribedChannels.insert("private-App.Models.User.\(uid)")
            subscribedChannels.insert("private-wallet.user.\(uid)")
            subscribedChannels.insert("presence-messenger.global")
        }

        if webSocketTask != nil, let sid = socketId, !sid.isEmpty {
            Task { await subscribePendingChannels(socketId: sid) }
            return
        }

        Task {
            if !hasFetchedRemoteConfig {
                hasFetchedRemoteConfig = true
                if let status = try? await AppEnvironment.shared.api.get("/messenger/status") {
                    if let parsed = Self.parseConfig(from: status) {
                        self.activeConfig = parsed
                    }
                }
            }
            self.openWebSocket()
        }
    }

    func subscribeConversation(id: Int = 0, uuid: String = "") {
        var added = false
        if id > 0 {
            let ch = "private-chat.conversation.\(id)"
            if subscribedChannels.insert(ch).inserted { added = true }
        }
        let cleanUuid = uuid.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanUuid.isEmpty {
            let ch = "private-messenger.conversation.\(cleanUuid)"
            if subscribedChannels.insert(ch).inserted { added = true }
        }
        ensureConnected()
        if added, let sid = socketId, !sid.isEmpty {
            Task { await subscribePendingChannels(socketId: sid) }
        }
    }

    func unsubscribeConversation(id: Int = 0, uuid: String = "") {
        var toRemove: [String] = []
        if id > 0 { toRemove.append("private-chat.conversation.\(id)") }
        let cleanUuid = uuid.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanUuid.isEmpty { toRemove.append("private-messenger.conversation.\(cleanUuid)") }
        for ch in toRemove {
            subscribedChannels.remove(ch)
            authorizedChannels.remove(ch)
            sendUnsubscribeFrame(channel: ch)
        }
    }

    func subscribeOrderTracking(orderId: Int) {
        guard orderId > 0 else { return }
        let ch1 = "private-order.\(orderId)"
        let ch2 = "private-tracking.order.\(orderId)"
        subscribedChannels.insert(ch1)
        subscribedChannels.insert(ch2)
        ensureConnected()
        if let sid = socketId, !sid.isEmpty {
            Task { await subscribePendingChannels(socketId: sid) }
        }
    }

    func unsubscribeOrderTracking(orderId: Int) {
        guard orderId > 0 else { return }
        for ch in ["private-order.\(orderId)", "private-tracking.order.\(orderId)"] {
            subscribedChannels.remove(ch)
            authorizedChannels.remove(ch)
            sendUnsubscribeFrame(channel: ch)
        }
    }

    func sendClientTyping(conversationId: Int = 0, conversationUuid: String = "", isTyping: Bool, isRecording: Bool = false) {
        let eventName = isRecording ? "client-recording" : "client-typing"
        let senderId = SessionStore.shared.userId
        let dataDict: [String: Any] = [
            "sender_id": senderId,
            "user_id": senderId,
            "is_typing": isTyping,
            "is_recording": isRecording
        ]
        if conversationId > 0 {
            let ch = "private-chat.conversation.\(conversationId)"
            if authorizedChannels.contains(ch) {
                sendJSONFrame(["event": eventName, "channel": ch, "data": dataDict])
            }
        }
        let cleanUuid = conversationUuid.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanUuid.isEmpty {
            let ch = "private-messenger.conversation.\(cleanUuid)"
            if authorizedChannels.contains(ch) {
                sendJSONFrame(["event": eventName, "channel": ch, "data": dataDict])
            }
        }
    }

    func disconnect() {
        intentionalDisconnect = true
        subscribedChannels.removeAll()
        authorizedChannels.removeAll()
        onlineUserIds.removeAll()
        recentEventKeys.removeAll()
        recentEventKeysOrder.removeAll()
        connectedUserId = 0
        disconnectSocketOnly()
    }

    private func disconnectSocketOnly() {
        reconnectTask?.cancel()
        reconnectTask = nil
        pingTask?.cancel()
        pingTask = nil
        authorizedChannels.removeAll()
        socketId = nil
        isConnected = false
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
    }

    // MARK: - Socket Lifecycle

    private func openWebSocket() {
        guard SessionStore.shared.isLoggedIn else { return }
        disconnectSocketOnly()
        intentionalDisconnect = false

        let cfg = activeConfig
        let scheme = cfg.useTLS ? "wss" : "ws"
        let isDefaultPort = (cfg.useTLS && cfg.port == 443) || (!cfg.useTLS && cfg.port == 80)
        let portSuffix = isDefaultPort ? "" : ":\(cfg.port)"
        let rawURL = "\(scheme)://\(cfg.host)\(portSuffix)/app/\(cfg.key)?protocol=7&client=lipslay-ios&version=\(AppConfig.versionName)&flash=false"
        guard let wsURL = URL(string: rawURL) else { return }

        guard let task = urlSession?.webSocketTask(with: wsURL) else { return }
        webSocketTask = task
        task.resume()
        receiveLoop(for: task)
        startPingKeepAlive(for: task)
    }

    private func startPingKeepAlive(for task: URLSessionWebSocketTask) {
        pingTask?.cancel()
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                if Task.isCancelled { break }
                guard let self, self.webSocketTask === task else { break }
                self.sendJSONFrame(["event": "pusher:ping", "data": [:]])
            }
        }
    }

    private func receiveLoop(for task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, self.webSocketTask === task else { return }
                switch result {
                case .success(let message):
                    switch message {
                    case .string(let text):
                        self.handleIncomingFrame(text)
                    case .data(let data):
                        if let text = String(data: data, encoding: .utf8) {
                            self.handleIncomingFrame(text)
                        }
                    @unknown default:
                        break
                    }
                    self.receiveLoop(for: task)

                case .failure:
                    self.socketId = nil
                    self.isConnected = false
                    self.authorizedChannels.removeAll()
                    self.webSocketTask = nil
                    if !self.intentionalDisconnect && ApiClient.isAppInForeground && SessionStore.shared.isLoggedIn {
                        self.scheduleReconnect()
                    }
                }
            }
        }
    }

    private func scheduleReconnect() {
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled, let self else { return }
            if !self.intentionalDisconnect && ApiClient.isAppInForeground && SessionStore.shared.isLoggedIn {
                self.openWebSocket()
            }
        }
    }

    private func handleIncomingFrame(_ raw: String) {
        guard let frame = LipslayJSON(string: raw) else { return }
        let event = frame.string("event")
        let channel = frame.string("channel")

        let parsedData: LipslayJSON = {
            if let dataStr = frame.value("data").string, let nested = LipslayJSON(string: dataStr) {
                return nested
            }
            return frame.json("data")
        }()

        switch event {
        case "pusher:connection_established":
            let sid = parsedData.string("socket_id")
            if !sid.isEmpty {
                socketId = sid
                isConnected = true
                Task { await subscribePendingChannels(socketId: sid) }
            }

        case "pusher:ping":
            sendJSONFrame(["event": "pusher:pong", "data": [:]])

        case "pusher_internal:subscription_succeeded", "pusher:subscription_succeeded":
            if !channel.isEmpty {
                authorizedChannels.insert(channel)
                if channel == "presence-messenger.global" {
                    let presence = parsedData.json("presence")
                    let idsObj = !presence.jsonArray("ids").isEmpty ? presence.jsonArray("ids") : parsedData.jsonArray("ids")
                    var nextIds: Set<Int> = []
                    for item in idsObj {
                        let uid = item.int
                        if uid > 0 { nextIds.insert(uid) }
                    }
                    onlineUserIds = nextIds
                }
            }

        case "pusher_internal:member_added", "pusher:member_added":
            if channel == "presence-messenger.global" {
                let uid = parsedData.int("user_id", default: parsedData.json("user_info").int("id"))
                if uid > 0 { onlineUserIds.insert(uid) }
            }

        case "pusher_internal:member_removed", "pusher:member_removed":
            if channel == "presence-messenger.global" {
                let uid = parsedData.int("user_id")
                if uid > 0 { onlineUserIds.remove(uid) }
            }

        case "pusher:error":
            let code = parsedData.int("code")
            if (4200...4299).contains(code) {
                scheduleReconnect()
            }

        default:
            guard !channel.isEmpty else { return }
            dispatchChannelEvent(channel: channel, event: event, payload: parsedData)
        }
    }

    private func dispatchChannelEvent(channel: String, event: String, payload: LipslayJSON) {
        let cleanEvent = event.hasPrefix(".") ? String(event.dropFirst()) : event
        if shouldDropDuplicateEvent(channel: channel, event: cleanEvent, payload: payload) {
            return
        }

        // 1. Wallet live balance sync (`private-wallet.user.{id}`)
        if channel.hasPrefix("private-wallet.user.") || cleanEvent == "WalletBalanceUpdated" {
            walletBalanceSubject.send(payload)
            return
        }

        // 2. Order & Live Driver tracking (`private-order.{id}` / `private-tracking.order.{id}`)
        if channel.hasPrefix("private-order.") || channel.hasPrefix("private-tracking.order.") {
            orderTrackingSubject.send(RealtimeEnvelope(channel: channel, event: cleanEvent, payload: payload))
            return
        }

        // 3. Call Ringing / Signal / Ended events
        if ["messenger.call.ringing", "CallRinging"].contains(cleanEvent) {
            let callObj = payload.json("call").raw != nil ? payload.json("call") : payload
            callRingingSubject.send(callObj)
            return
        }
        if ["messenger.call.ended", "CallEnded"].contains(cleanEvent) {
            let callObj = payload.json("call").raw != nil ? payload.json("call") : payload
            callEndedSubject.send(callObj)
            return
        }
        if ["messenger.call.signal", "CallSignalSent", "MessengerCallSignal", "App\\Events\\MessengerCallSignal"].contains(cleanEvent) {
            let sigObj = payload.json("signal").raw != nil ? payload.json("signal") : payload
            callSignalSubject.send(sigObj)
            return
        }
        if ["MessengerCallState", "App\\Events\\MessengerCallState", "messenger.call.state"].contains(cleanEvent) {
            let stateStr = payload.string("state", default: payload.string("status")).lowercased()
            if ["ended", "rejected", "declined", "cancelled", "canceled", "missed"].contains(stateStr) {
                let callObj = payload.json("call").raw != nil ? payload.json("call") : payload
                callEndedSubject.send(callObj)
            } else if stateStr == "ringing" {
                let callObj = payload.json("call").raw != nil ? payload.json("call") : payload
                callRingingSubject.send(callObj)
            } else {
                callSignalSubject.send(payload)
            }
            return
        }

        // 4. User-level message notifications + automatic `/delivered` receipt ack
        if channel.hasPrefix("private-chat.user.") || channel.hasPrefix("private-App.Models.User.") {
            if ["MessageSent", "message.sent", "messenger.message.sent", "MessengerMessageSent"].contains(cleanEvent) {
                let msgObj = payload.json("message").raw != nil ? payload.json("message") : payload
                let senderId = msgObj.int("sender_id", default: payload.int("sender_id"))
                let convUuid = payload.string("conversation_uuid", default: msgObj.string("conversation_uuid", default: msgObj.string("chat_uuid")))
                if senderId > 0 && senderId != SessionStore.shared.userId && !convUuid.isEmpty {
                    Task {
                        _ = try? await AppEnvironment.shared.api.post("/messenger/conversations/\(convUuid)/delivered", [:])
                    }
                }
                inboxMessageSubject.send(payload)
            } else if ["MessageDeleted", "message.deleted", "messenger.message.deleted", "MessengerMessageDeleted"].contains(cleanEvent) {
                messageDeletedSubject.send(payload)
            }
            return
        }

        // 5. Active thread events (`private-chat.conversation.{id}` / `private-messenger.conversation.{uuid}`)
        if channel.hasPrefix("private-chat.conversation.") || channel.hasPrefix("private-messenger.conversation.") {
            if ["MessageSent", "message.sent", "messenger.message.sent", "MessengerMessageSent"].contains(cleanEvent) {
                let msgObj = payload.json("message").raw != nil ? payload.json("message") : payload
                let senderId = msgObj.int("sender_id", default: payload.int("sender_id"))
                let convUuid = channel.hasPrefix("private-messenger.conversation.")
                    ? String(channel.dropFirst("private-messenger.conversation.".count))
                    : payload.string("conversation_uuid", default: msgObj.string("conversation_uuid"))
                if senderId > 0 && senderId != SessionStore.shared.userId && !convUuid.isEmpty {
                    Task {
                        _ = try? await AppEnvironment.shared.api.post("/messenger/conversations/\(convUuid)/delivered", [:])
                    }
                }
            } else if ["MessageDeleted", "message.deleted", "messenger.message.deleted", "MessengerMessageDeleted"].contains(cleanEvent) {
                messageDeletedSubject.send(payload)
            }
            conversationEventSubject.send(RealtimeEnvelope(channel: channel, event: cleanEvent, payload: payload))
        }
    }

    private func shouldDropDuplicateEvent(channel: String, event: String, payload: LipslayJSON) -> Bool {
        let keys = Self.buildDedupeKeys(channel: channel, event: event, root: payload)
        guard !keys.isEmpty else { return false }
        if keys.contains(where: { recentEventKeys.contains($0) }) {
            recordEventKeys(keys)
            return true
        }
        recordEventKeys(keys)
        return false
    }

    private func recordEventKeys(_ keys: [String]) {
        for key in keys where !key.isEmpty {
            if recentEventKeys.insert(key).inserted {
                recentEventKeysOrder.append(key)
                if recentEventKeysOrder.count > 300 {
                    let evicted = recentEventKeysOrder.removeFirst()
                    recentEventKeys.remove(evicted)
                }
            }
        }
    }

    private static func buildDedupeKeys(channel: String, event: String, root: LipslayJSON) -> [String] {
        let ch = channel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let ev = event.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let msg: LipslayJSON = {
            if root.json("message").object != nil { return root.json("message") }
            if root.json("data").json("message").object != nil { return root.json("data").json("message") }
            if root.json("data").object != nil { return root.json("data") }
            return root
        }()

        var idTokens: [String] = []
        let clientMsgId = [
            msg.string("client_message_id"),
            root.string("client_message_id"),
            msg.string("temp_id")
        ].first(where: { !$0.isEmpty }) ?? ""
        if !clientMsgId.isEmpty {
            idTokens.append("cmid:\(clientMsgId)")
        }

        let chatMsgId = msg.int("chat_message_id", default: root.int("chat_message_id"))
        if chatMsgId > 0 {
            idTokens.append("chat_msg:\(chatMsgId)")
        }

        let rawId = msg.int("id", default: root.int("id"))
        if rawId > 0 {
            idTokens.append("id:\(rawId)")
        }

        let uuid = [msg.string("uuid"), root.string("uuid")].first(where: { !$0.isEmpty }) ?? ""
        if !uuid.isEmpty {
            idTokens.append("uuid:\(uuid)")
        }

        let callObj = root.json("call").object != nil ? root.json("call") : root
        let callId = [callObj.string("call_id"), root.string("call_id")].first(where: { !$0.isEmpty }) ?? ""
        if !callId.isEmpty {
            idTokens.append("call:\(callId)")
        }

        let sigId = root.json("signal").int("id", default: root.int("signal_id"))
        if sigId > 0 {
            idTokens.append("sigid:\(sigId)")
        }

        let orderId = root.json("order").int("id", default: root.int("order_id"))
        if orderId > 0 {
            idTokens.append("order:\(orderId)")
        }

        let isMessageEvent = ev.contains("messagesent")
            || ev.contains("message.sent")
            || ev.contains("newmessage")
            || ev.contains("message.created")
        if isMessageEvent {
            let senderId = msg.int("sender_id", default: msg.json("sender").int("id", default: root.int("sender_id")))
            let body = (msg.string("message").isEmpty ? msg.string("body") : msg.string("message"))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let media = [
                msg.string("media_url"),
                msg.string("attachment_url"),
                msg.string("audio_url"),
                msg.string("video_url")
            ].first(where: { !$0.isEmpty }) ?? ""
            let msgType = msg.string("type", default: "text").lowercased()
            if senderId > 0 && (!body.isEmpty || !media.isEmpty) {
                let bucket = Int(Date().timeIntervalSince1970 / 4.0)
                let mediaTail = (media as NSString).lastPathComponent.lowercased()
                let sig = "\(senderId):\(msgType):\(body.prefix(80).lowercased()):\(mediaTail)"
                idTokens.append("sig:\(bucket):\(sig)")
                idTokens.append("sig:\(bucket - 1):\(sig)")
            }
        }

        return idTokens.map { "\(ch)|\(ev)|\($0)" }
    }

    // MARK: - Channel Subscription & `/broadcasting/auth`

    private func subscribePendingChannels(socketId: String) async {
        guard let token = SessionStore.shared.token, !token.isEmpty else { return }
        let channels = Array(subscribedChannels)
        for ch in channels {
            if authorizedChannels.contains(ch) { continue }
            if !ch.hasPrefix("private-") && !ch.hasPrefix("presence-") {
                sendJSONFrame(["event": "pusher:subscribe", "data": ["channel": ch]])
                continue
            }
            guard let authResponse = await authorizePrivateChannel(channel: ch, socketId: socketId, token: token) else {
                continue
            }
            let authToken = authResponse.string("auth")
            guard !authToken.isEmpty else { continue }
            var subData: [String: Any] = [
                "channel": ch,
                "auth": authToken
            ]
            let channelData = authResponse.string("channel_data")
            if !channelData.isEmpty {
                subData["channel_data"] = channelData
            }
            sendJSONFrame(["event": "pusher:subscribe", "data": subData])
        }
    }

    private func authorizePrivateChannel(channel: String, socketId: String, token: String) async -> LipslayJSON? {
        guard let url = URL(string: activeConfig.authEndpoint) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("ios", forHTTPHeaderField: "X-App-Platform")
        req.setValue("customer", forHTTPHeaderField: "X-Lipslay-App")

        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let encSid = socketId.addingPercentEncoding(withAllowedCharacters: allowed) ?? socketId
        let encCh = channel.addingPercentEncoding(withAllowedCharacters: allowed) ?? channel
        req.httpBody = "socket_id=\(encSid)&channel_name=\(encCh)".data(using: .utf8)

        guard let (data, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            return nil
        }
        return ApiClient.parse(data)
    }

    private func sendUnsubscribeFrame(channel: String) {
        sendJSONFrame(["event": "pusher:unsubscribe", "data": ["channel": channel]])
    }

    private func sendJSONFrame(_ dict: [String: Any]) {
        guard let task = webSocketTask,
              let data = try? JSONSerialization.data(withJSONObject: dict),
              let text = String(data: data, encoding: .utf8) else {
            return
        }
        task.send(.string(text)) { _ in }
    }

    private static func parseConfig(from root: LipslayJSON) -> SocketConfig? {
        let p = root.json("pusher")
        if p.object != nil {
            if !p.bool("enabled", default: true) { return nil }
            let key = p.string("key").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { return nil }
            let useTLS = p.bool("force_tls", default: true)
            let host = p.string("ws_host").trimmingCharacters(in: .whitespacesAndNewlines)
            let port = p.int("ws_port", default: useTLS ? 443 : 80)
            return SocketConfig(
                key: key,
                host: host.isEmpty ? AppConfig.pusherHost : host,
                port: port,
                useTLS: useTLS,
                authEndpoint: AppConfig.pusherAuthEndpoint
            )
        }
        let topKey = root.string("pusher_key").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !topKey.isEmpty else { return nil }
        let scheme = root.string("pusher_scheme", default: "https").lowercased()
        let useTLS = (scheme == "https" || scheme == "wss")
        let host = root.string("pusher_host").trimmingCharacters(in: .whitespacesAndNewlines)
        let port = root.int("pusher_port", default: useTLS ? 443 : 6001)
        return SocketConfig(
            key: topKey,
            host: host.isEmpty ? AppConfig.pusherHost : host,
            port: port,
            useTLS: useTLS,
            authEndpoint: AppConfig.pusherAuthEndpoint
        )
    }
}
