import Foundation
import Combine
import Network

extension Notification.Name {
    static let partnerSoketiEventReceived = Notification.Name("LipslayPartnerHubSoketiEventReceived")
}

/// Lightweight native `URLSessionWebSocketTask` Pusher-protocol v7 client connecting to Lipslay's Soketi server (`wss://lipslay.ae/app/lipslay-key?protocol=7&client=ios-partnerhub&version=1.0`).
/// Broadcasts `.partnerSoketiEventReceived` on real-time messenger/call events with silent fallback to HTTP polling on disconnect.
final class PartnerSoketiRealtimeClient: ObservableObject, @unchecked Sendable {
    static let shared = PartnerSoketiRealtimeClient()

    @MainActor @Published private(set) var eventTick: Int = 0

    private let endpointURLString = "wss://lipslay.ae/app/lipslay-key?protocol=7&client=ios-partnerhub&version=1.0"
    private let stateLock = NSLock()
    private let pathMonitorQueue = DispatchQueue(label: "com.lipslay.partnerhub.soketi.network", qos: .utility)

    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var pathMonitor: NWPathMonitor?

    private var currentUserId: Int?
    private var activeConversationChannels: Set<String> = []
    private var subscribedChannels: Set<String> = []
    private var socketId: String?
    private var isShouldStayConnected: Bool = false
    private var isNetworkAvailable: Bool = true
    private var reconnectAttempt: Int = 0

    private let urlSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 60
        return URLSession(configuration: cfg)
    }()

    private init() {}

    func connectIfAuthenticated(userId: Int?) {
        guard let token = KeychainService.shared.readToken(), !token.isEmpty else {
            disconnect()
            return
        }

        stateLock.lock()
        let resolvedUid = (userId ?? 0) > 0 ? userId : KeychainService.shared.readProfile()?.id
        let userChanged = (resolvedUid != nil && resolvedUid != currentUserId)
        if let resolvedUid, resolvedUid > 0 {
            currentUserId = resolvedUid
        }
        isShouldStayConnected = true
        let alreadyConnected = (webSocketTask != nil && webSocketTask?.state == .running)
        stateLock.unlock()

        if alreadyConnected {
            startPathMonitorIfNeeded()
            if userChanged {
                subscribeBaselineChannels()
            }
            return
        }

        startPathMonitorIfNeeded()
        openSocketConnection()
    }

    func disconnect() {
        stateLock.lock()
        isShouldStayConnected = false
        isNetworkAvailable = true
        reconnectAttempt = 0
        socketId = nil
        subscribedChannels.removeAll()
        let taskToCancel = webSocketTask
        webSocketTask = nil
        let rTask = receiveTask
        receiveTask = nil
        let pTask = pingTask
        pingTask = nil
        let recTask = reconnectTask
        reconnectTask = nil
        let monitorToCancel = pathMonitor
        pathMonitor = nil
        stateLock.unlock()

        monitorToCancel?.cancel()
        rTask?.cancel()
        pTask?.cancel()
        recTask?.cancel()
        taskToCancel?.cancel(with: .goingAway, reason: nil)
    }

    func subscribeConversation(conversationId: String, conversationUuid: String? = nil) {
        var channels: Set<String> = []
        let cleanId = conversationId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanId.isEmpty {
            if cleanId.hasPrefix("chat.conversation.") {
                channels.insert(cleanId)
                channels.insert("private-\(cleanId)")
            } else if cleanId.hasPrefix("messenger.conversation.") {
                channels.insert("private-\(cleanId)")
            } else {
                channels.insert("chat.conversation.\(cleanId)")
                channels.insert("private-chat.conversation.\(cleanId)")
            }
        }
        if let uuid = conversationUuid?.trimmingCharacters(in: .whitespacesAndNewlines), !uuid.isEmpty {
            if uuid.hasPrefix("chat.conversation.") {
                channels.insert(uuid)
                channels.insert("private-\(uuid)")
            } else if uuid.hasPrefix("messenger.conversation.") {
                channels.insert("private-\(uuid)")
            } else {
                channels.insert("chat.conversation.\(uuid)")
                channels.insert("private-chat.conversation.\(uuid)")
                channels.insert("private-messenger.conversation.\(uuid)")
            }
        }
        guard !channels.isEmpty else { return }

        stateLock.lock()
        activeConversationChannels = channels
        let currentSocket = socketId
        stateLock.unlock()

        if currentSocket != nil {
            for ch in channels {
                Task { [weak self] in
                    await self?.subscribeChannel(ch)
                }
            }
        }
    }

    func unsubscribeConversation() {
        stateLock.lock()
        let oldChannels = activeConversationChannels
        activeConversationChannels.removeAll()
        for ch in oldChannels {
            subscribedChannels.remove(ch)
        }
        stateLock.unlock()

        for ch in oldChannels {
            sendEvent(event: "pusher:unsubscribe", data: ["channel": ch])
        }
    }

    // MARK: - Network Reachability & Connection Lifecycle

    private func startPathMonitorIfNeeded() {
        stateLock.lock()
        if pathMonitor != nil {
            stateLock.unlock()
            return
        }
        let monitor = NWPathMonitor()
        pathMonitor = monitor
        stateLock.unlock()

        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = (path.status == .satisfied)
            Task { @MainActor [weak self] in
                self?.handleNetworkPathChanged(isSatisfied: satisfied)
            }
        }
        monitor.start(queue: pathMonitorQueue)
    }

    @MainActor
    private func handleNetworkPathChanged(isSatisfied: Bool) {
        stateLock.lock()
        let wasAvailable = isNetworkAvailable
        isNetworkAvailable = isSatisfied
        let stayConnected = isShouldStayConnected
        let hasActiveSocket = (webSocketTask != nil && webSocketTask?.state == .running)
        let recToCancel: Task<Void, Never>? = isSatisfied ? nil : reconnectTask
        if !isSatisfied {
            reconnectTask = nil
        }
        let shouldReconnect = isSatisfied && !wasAvailable && stayConnected && !hasActiveSocket && reconnectTask == nil
        let attempt = reconnectAttempt
        if shouldReconnect {
            reconnectAttempt = min(attempt + 1, 5)
        }
        stateLock.unlock()

        recToCancel?.cancel()

        if shouldReconnect {
            scheduleReconnect(attempt: attempt)
        }
    }

    private func openSocketConnection() {
        guard let url = URL(string: endpointURLString) else { return }

        stateLock.lock()
        guard isShouldStayConnected, isNetworkAvailable else {
            stateLock.unlock()
            return
        }
        reconnectTask?.cancel()
        reconnectTask = nil
        receiveTask?.cancel()
        pingTask?.cancel()
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        socketId = nil
        subscribedChannels.removeAll()

        let task = urlSession.webSocketTask(with: url)
        webSocketTask = task
        stateLock.unlock()

        task.resume()
        startReceiveLoop(for: task)
        startPingLoop(for: task)
    }

    private func startReceiveLoop(for task: URLSessionWebSocketTask) {
        let loopTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let message = try await task.receive()
                    guard let self else { return }
                    switch message {
                    case .string(let text):
                        self.handleRawMessage(text)
                    case .data(let data):
                        if let text = String(data: data, encoding: .utf8) {
                            self.handleRawMessage(text)
                        }
                    @unknown default:
                        break
                    }
                } catch {
                    self?.handleDisconnect(for: task)
                    return
                }
            }
        }
        stateLock.lock()
        receiveTask = loopTask
        stateLock.unlock()
    }

    private func startPingLoop(for task: URLSessionWebSocketTask) {
        let pinger = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 25_000_000_000)
                guard !Task.isCancelled, let self else { return }
                self.stateLock.lock()
                let isSame = (self.webSocketTask === task) && self.isShouldStayConnected
                self.stateLock.unlock()
                guard isSame else { return }
                self.sendEvent(event: "pusher:ping", data: [:])
            }
        }
        stateLock.lock()
        pingTask = pinger
        stateLock.unlock()
    }

    private func handleDisconnect(for task: URLSessionWebSocketTask) {
        stateLock.lock()
        guard webSocketTask === task else {
            stateLock.unlock()
            return
        }
        webSocketTask = nil
        socketId = nil
        subscribedChannels.removeAll()
        let stayConnected = isShouldStayConnected
        let networkAvailable = isNetworkAvailable
        let attempt = reconnectAttempt
        if stayConnected && networkAvailable {
            reconnectAttempt = min(attempt + 1, 5)
        }
        stateLock.unlock()

        guard stayConnected, networkAvailable else { return }
        scheduleReconnect(attempt: attempt)
    }

    private func scheduleReconnect(attempt: Int) {
        let delaySeconds = min(30.0, pow(2.0, Double(attempt)) * 1.5)
        let rec = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.openSocketConnection()
        }
        stateLock.lock()
        if isShouldStayConnected && isNetworkAvailable {
            reconnectTask?.cancel()
            reconnectTask = rec
        } else {
            rec.cancel()
        }
        stateLock.unlock()
    }

    // MARK: - Pusher Frame Handling

    private func handleRawMessage(_ text: String) {
        guard let rawData = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any] else {
            return
        }

        let eventName = (json["event"] as? String) ?? ""
        let channel = (json["channel"] as? String) ?? ""
        let payloadDict: [String: Any]
        if let dict = json["data"] as? [String: Any] {
            payloadDict = dict
        } else if let str = json["data"] as? String,
                  let innerData = str.data(using: .utf8),
                  let innerDict = try? JSONSerialization.jsonObject(with: innerData) as? [String: Any] {
            payloadDict = innerDict
        } else {
            payloadDict = [:]
        }

        if eventName == "pusher:connection_established" {
            let sid = (payloadDict["socket_id"] as? String) ?? ""
            stateLock.lock()
            socketId = sid.isEmpty ? nil : sid
            reconnectAttempt = 0
            stateLock.unlock()
            subscribeBaselineChannels()
            return
        }

        if eventName == "pusher:ping" {
            sendEvent(event: "pusher:pong", data: [:])
            return
        }

        if eventName.hasPrefix("pusher:") || eventName.hasPrefix("pusher_internal:") {
            return
        }

        var userInfo: [String: Any] = [
            "event": eventName,
            "channel": channel
        ]
        if !payloadDict.isEmpty {
            userInfo["data"] = payloadDict
            if let convId = payloadDict["conversation_id"] ?? payloadDict["chat_uuid"] ?? payloadDict["conversation_uuid"] {
                userInfo["conversation_id"] = "\(convId)"
            }
            if let callId = payloadDict["call_id"] {
                userInfo["call_id"] = "\(callId)"
            }
        }

        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.eventTick &+= 1
            }
            NotificationCenter.default.post(
                name: .partnerSoketiEventReceived,
                object: nil,
                userInfo: userInfo
            )
        }
    }

    private func subscribeBaselineChannels() {
        stateLock.lock()
        let uid = currentUserId ?? KeychainService.shared.readProfile()?.id ?? 0
        let activeConvs = activeConversationChannels
        stateLock.unlock()

        var targetChannels: [String] = []
        if uid > 0 {
            targetChannels.append("private-user.\(uid)")
            targetChannels.append("private-App.Models.User.\(uid)")
            targetChannels.append("user.\(uid)")
        }
        targetChannels.append(contentsOf: activeConvs)

        for ch in targetChannels {
            Task { [weak self] in
                await self?.subscribeChannel(ch)
            }
        }
    }

    private func withStateLock<T>(_ body: () -> T) -> T {
        stateLock.lock()
        defer { stateLock.unlock() }
        return body()
    }

    private func subscribeChannel(_ channel: String) async {
        let sid: String? = withStateLock {
            if subscribedChannels.contains(channel) {
                return nil
            }
            return socketId
        }

        guard let sid, !sid.isEmpty else { return }

        var payload: [String: Any] = ["channel": channel]
        if channel.hasPrefix("private-") || channel.hasPrefix("presence-") {
            if let auth = await fetchChannelAuth(socketId: sid, channelName: channel) {
                payload["auth"] = auth.auth
                if let channelData = auth.channelData {
                    payload["channel_data"] = channelData
                }
            } else {
                // Skip unauthenticated private subscription cleanly; HTTP polling remains active
                return
            }
        }

        withStateLock {
            _ = subscribedChannels.insert(channel)
        }

        sendEvent(event: "pusher:subscribe", data: payload)
    }

    private func fetchChannelAuth(socketId: String, channelName: String) async -> (auth: String, channelData: String?)? {
        guard let token = KeychainService.shared.readToken(), !token.isEmpty else { return nil }
        let origin = PartnerURLNormalizer.defaultOrigin.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let bodyDict: [String: Any] = [
            "socket_id": socketId,
            "channel_name": channelName
        ]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyDict) else { return nil }

        for path in ["/api/broadcasting/auth", "/broadcasting/auth"] {
            guard let url = URL(string: origin + path) else { continue }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.setValue("ios", forHTTPHeaderField: "X-App-Platform")
            req.setValue("partner-hub", forHTTPHeaderField: "X-Lipslay-App")
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.httpBody = bodyData

            if let (data, response) = try? await urlSession.data(for: req),
               let http = response as? HTTPURLResponse,
               (200..<300).contains(http.statusCode),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let authStr = json["auth"] as? String,
               !authStr.isEmpty {
                return (authStr, json["channel_data"] as? String)
            }
        }
        return nil
    }

    private func sendEvent(event: String, data: [String: Any]) {
        stateLock.lock()
        let task = webSocketTask
        stateLock.unlock()
        guard let task else { return }

        let frame: [String: Any] = [
            "event": event,
            "data": data
        ]
        guard let jsonData = try? JSONSerialization.data(withJSONObject: frame),
              let jsonText = String(data: jsonData, encoding: .utf8) else {
            return
        }
        task.send(.string(jsonText)) { _ in }
    }
}
