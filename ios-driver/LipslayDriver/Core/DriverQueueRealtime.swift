import Foundation
import UIKit
import Combine

extension Notification.Name {
    static let driverRealtimeChatEvent = Notification.Name("com.lipslay.driver.realtimeChatEvent")
    static let driverUrgentDispatchReceived = Notification.Name("com.lipslay.driver.urgentDispatchReceived")
}

// MARK: - Native Soketi / Pusher Protocol v7 Realtime Client (`LOCK-171` Queue + Private Chat Channels)
@MainActor
final class DriverQueueRealtime: ObservableObject {
    static let shared = DriverQueueRealtime()

    @Published private(set) var isConnected: Bool = false
    @Published private(set) var isSubscribed: Bool = false
    @Published private(set) var socketId: String = ""
    @Published private(set) var lastEventName: String = ""

    private var webSocketTask: URLSessionWebSocketTask?
    private var urlSession: URLSession?
    private var pingTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var reconnectAttempt: Int = 0
    private var subscribedUserId: Int = 0
    private var subscribedChannels: Set<String> = []
    private var activeConversationIds: Set<String> = []
    private var manualDisconnect: Bool = false

    private let watchedQueueEvents: Set<String> = [
        "BookingConfirmed",
        "OrderAssigned",
        "DriverOrderAssigned",
        "OrderStatusUpdated",
        "DriverQueueUpdated",
        "DriverBroadcastJob",
        "BroadcastJobCreated",
        "UrgentDriverDispatch",
        "DriverDispatchBroadcast",
        "NewDispatch",
        "ShopDispatch",
        "B2BDispatch",
        "DispatchAssigned",
        "UrgentDispatch"
    ]

    private let urgentDispatchEvents: Set<String> = [
        "OrderAssigned",
        "DriverOrderAssigned",
        "DriverBroadcastJob",
        "BroadcastJobCreated",
        "UrgentDriverDispatch",
        "DriverDispatchBroadcast",
        "NewDispatch",
        "ShopDispatch",
        "B2BDispatch",
        "DispatchAssigned",
        "UrgentDispatch"
    ]

    private let watchedChatAndCallEvents: Set<String> = [
        "MessageSent",
        "NewMessage",
        "ChatMessageSent",
        "MessengerMessageSent",
        "MessageDelivered",
        "MessageRead",
        "MessageUpdated",
        "MessageEdited",
        "MessageDeleted",
        "MessageReactionUpdated",
        "ConversationUpdated",
        "PresenceUpdated",
        "UserPresenceChanged",
        "UserTyping",
        "TypingStarted",
        "IncomingCall",
        "CallInitiated",
        "CallSignal",
        "CallStateChanged",
        "CallEnded"
    ]

    var wsEndpointURL: URL? {
        let urlString = "wss://\(DriverConfig.pusherHost):\(DriverConfig.pusherPort)/app/\(DriverConfig.pusherAppKey)?protocol=7&client=ios-driver&version=\(DriverConfig.appVersion)&flash=false"
        return URL(string: urlString)
    }

    func connectIfNeeded() {
        let session = DriverSessionStore.shared
        guard session.isLoggedIn, session.userId > 0, session.dutyOn else {
            disconnect()
            return
        }
        if isConnected && subscribedUserId == session.userId && webSocketTask != nil {
            return
        }
        manualDisconnect = false
        startConnection()
    }

    func disconnect() {
        manualDisconnect = true
        reconnectTask?.cancel()
        reconnectTask = nil
        pingTask?.cancel()
        pingTask = nil
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
        isConnected = false
        isSubscribed = false
        socketId = ""
        subscribedUserId = 0
        subscribedChannels.removeAll()
        activeConversationIds.removeAll()
    }

    func subscribeToConversation(_ idOrUuid: String) {
        let trimmed = idOrUuid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        activeConversationIds.insert(trimmed)
        guard isConnected, !socketId.isEmpty else {
            connectIfNeeded()
            return
        }
        let channelName = "private-chat.conversation.\(trimmed)"
        guard !subscribedChannels.contains(channelName) else { return }
        Task {
            await authenticateAndSubscribeChannel(channelName: channelName, socketId: socketId)
        }
    }

    func unsubscribeFromConversation(_ idOrUuid: String) {
        let trimmed = idOrUuid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        activeConversationIds.remove(trimmed)
        let channelName = "private-chat.conversation.\(trimmed)"
        if subscribedChannels.remove(channelName) != nil {
            sendJSONFrame([
                "event": "pusher:unsubscribe",
                "data": ["channel": channelName]
            ])
        }
    }

    private func startConnection() {
        reconnectTask?.cancel()
        pingTask?.cancel()
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        subscribedChannels.removeAll()

        guard let url = wsEndpointURL else { return }
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.waitsForConnectivity = true
        let session = URLSession(configuration: config)
        self.urlSession = session

        let task = session.webSocketTask(with: url)
        self.webSocketTask = task
        task.resume()

        listenForNextMessage(task: task)
        startHeartbeatPingLoop()
    }

    private func listenForNextMessage(task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, self.webSocketTask === task else { return }
                switch result {
                case .success(let message):
                    switch message {
                    case .string(let text):
                        await self.handleRawTextFrame(text)
                    case .data(let data):
                        if let text = String(data: data, encoding: .utf8) {
                            await self.handleRawTextFrame(text)
                        }
                    @unknown default:
                        break
                    }
                    self.listenForNextMessage(task: task)
                case .failure:
                    self.isConnected = false
                    self.isSubscribed = false
                    self.subscribedChannels.removeAll()
                    self.scheduleExponentialReconnect()
                }
            }
        }
    }

    private func handleRawTextFrame(_ text: String) async {
        guard let rawData = text.data(using: .utf8),
              let outer = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any] else {
            return
        }

        let event = outer.string("event")
        let channel = outer.string("channel")
        guard !event.isEmpty else { return }

        if event == "pusher:connection_established" {
            let innerDict = parseInnerData(outer["data"])
            let sid = innerDict.string("socket_id")
            if !sid.isEmpty {
                self.socketId = sid
                self.isConnected = true
                self.reconnectAttempt = 0
                await subscribeAllDefaultAndActiveChannels(socketId: sid)
            }
            return
        }

        if event == "pusher:ping" {
            sendJSONFrame(["event": "pusher:pong", "data": [String: Any]()])
            return
        }

        if event == "pusher_internal:subscription_succeeded" || event == "pusher:subscription_succeeded" {
            self.isSubscribed = true
            return
        }

        // Normalize Laravel event name (e.g. "App\\Events\\OrderAssigned" or ".MessageSent" -> "MessageSent")
        let shortEvent = event
            .components(separatedBy: "\\")
            .last?
            .trimmingCharacters(in: CharacterSet(charactersIn: ".")) ?? event

        let innerPayload = parseInnerData(outer["data"])

        if watchedQueueEvents.contains(shortEvent) || watchedQueueEvents.contains(event) {
            self.lastEventName = shortEvent
            let payloadType = innerPayload.string("type", fallback: innerPayload.string("event")).lowercased()
            let isUrgentDispatch = urgentDispatchEvents.contains(shortEvent)
                || urgentDispatchEvents.contains(event)
                || ["driver_dispatch", "broadcast_job", "urgent_dispatch", "driver_broadcast", "open_broadcast", "order_assigned", "dispatch", "dispatch_assigned", "new_dispatch", "shop_dispatch", "b2b_dispatch"].contains(payloadType)
            if isUrgentDispatch {
                var dispatchPayload = innerPayload
                if dispatchPayload["dispatch_type"] == nil {
                    let lower = shortEvent.lowercased()
                    if lower.contains("shop") || payloadType.contains("shop") {
                        dispatchPayload["dispatch_type"] = "shop"
                    } else if lower.contains("b2b") || payloadType.contains("b2b") {
                        dispatchPayload["dispatch_type"] = "b2b"
                    }
                }
                DriverBookingStore.shared.ingestIncomingDispatchPush(dispatchPayload)
                NotificationCenter.default.post(
                    name: .driverUrgentDispatchReceived,
                    object: nil,
                    userInfo: dispatchPayload
                )
            }
            let generator = UINotificationFeedbackGenerator()
            generator.notificationOccurred(.success)
            await DriverBookingStore.shared.refreshAll(refreshDuty: false)
        }

        if channel.hasPrefix("private-chat.") || watchedChatAndCallEvents.contains(shortEvent) {
            self.lastEventName = shortEvent
            NotificationCenter.default.post(
                name: .driverRealtimeChatEvent,
                object: nil,
                userInfo: [
                    "event": shortEvent,
                    "channel": channel,
                    "data": innerPayload
                ]
            )
            if shortEvent.lowercased().contains("call") {
                await DriverVoipCallManager.shared.handleRealtimeCallEvent(name: shortEvent, payload: innerPayload)
            }
        }
    }

    private func subscribeAllDefaultAndActiveChannels(socketId: String) async {
        let session = DriverSessionStore.shared
        let uid = session.userId
        guard session.isLoggedIn, session.dutyOn, uid > 0, !socketId.isEmpty else { return }
        self.subscribedUserId = uid

        await authenticateAndSubscribeChannel(channelName: "private-driver.queue.\(uid)", socketId: socketId)
        await authenticateAndSubscribeChannel(channelName: "private-chat.user.\(uid)", socketId: socketId)

        for convId in activeConversationIds {
            await authenticateAndSubscribeChannel(channelName: "private-chat.conversation.\(convId)", socketId: socketId)
        }
    }

    private func authenticateAndSubscribeChannel(channelName: String, socketId: String) async {
        guard !socketId.isEmpty, !subscribedChannels.contains(channelName) else { return }

        var authSignature = ""
        var channelData: String?

        let body: [String: Any] = [
            "socket_id": socketId,
            "channel_name": channelName
        ]

        if let authRes = try? await DriverApiClient.shared.request("POST", path: DriverConfig.pusherAuthEndpoint, body: body, withAuth: true) {
            authSignature = authRes.string("auth")
            let cd = authRes.string("channel_data")
            if !cd.isEmpty { channelData = cd }
        } else if let fallbackRes = try? await DriverApiClient.shared.post("/broadcasting/auth", body: body) {
            authSignature = fallbackRes.string("auth")
            let cd = fallbackRes.string("channel_data")
            if !cd.isEmpty { channelData = cd }
        }

        guard !authSignature.isEmpty else { return }

        var subData: [String: Any] = [
            "auth": authSignature,
            "channel": channelName
        ]
        if let channelData {
            subData["channel_data"] = channelData
        }

        subscribedChannels.insert(channelName)
        sendJSONFrame([
            "event": "pusher:subscribe",
            "data": subData
        ])
    }

    private func sendJSONFrame(_ payload: [String: Any]) {
        guard let task = webSocketTask,
              let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8) else {
            return
        }
        task.send(.string(text)) { _ in }
    }

    private func startHeartbeatPingLoop() {
        pingTask?.cancel()
        pingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 50_000_000_000)
                guard let self, !Task.isCancelled, self.isConnected else { continue }
                self.sendJSONFrame(["event": "pusher:ping", "data": [String: Any]()])
            }
        }
    }

    private func scheduleExponentialReconnect() {
        guard !manualDisconnect, DriverSessionStore.shared.isLoggedIn, DriverSessionStore.shared.dutyOn else { return }
        reconnectTask?.cancel()
        let attempt = min(reconnectAttempt, 5)
        reconnectAttempt += 1
        let baseDelay = pow(2.0, Double(attempt))
        let jitter = Double.random(in: 0.0...0.6)
        let delaySeconds = min(30.0, baseDelay + jitter)

        reconnectTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
            guard let self, !Task.isCancelled, !self.manualDisconnect, DriverSessionStore.shared.isLoggedIn, DriverSessionStore.shared.dutyOn else { return }
            self.startConnection()
        }
    }

    private func parseInnerData(_ raw: Any?) -> [String: Any] {
        if let dict = raw as? [String: Any] {
            return dict
        }
        if let str = raw as? String,
           let d = str.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            return dict
        }
        return [:]
    }
}
