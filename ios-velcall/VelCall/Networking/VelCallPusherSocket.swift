import Foundation

public struct VelCallSocketEvent: Sendable {
    public let channel: String
    public let event: String
    public let payloadJSON: String

    public init(channel: String, event: String, payloadJSON: String) {
        self.channel = channel
        self.event = event
        self.payloadJSON = payloadJSON
    }
}

/// Native zero-dependency Pusher Protocol v7 WebSocket client for VelCall iOS.
/// Fixes port-stripping (`host:6001` never becomes `host:6001:6001`), blocks client-* events on
/// `messenger.global`, handles private-channel auth via `/api/broadcasting/auth`, and auto-reconnects
/// with jittered exponential backoff (350ms -> 30s, max 10 attempts).
public final class VelCallPusherSocket: @unchecked Sendable {
    public static let shared = VelCallPusherSocket()

    public var host: String = "velcall.com"
    public var appKey: String = "velcall-reverb-key"
    public var useTLS: Bool = true
    public var port: Int? = nil

    public var onEvent: (@Sendable (VelCallSocketEvent) -> Void)?
    public var onStateChange: (@Sendable (Bool) -> Void)?

    private let lock = NSLock()
    private let session: URLSession
    private var wsTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?

    private var bearerToken: String?
    private var currentUserId: Int?
    private var socketId: String?
    private var subscribedChannels: Set<String> = []
    private var reconnectAttempt: Int = 0
    private var manualDisconnect: Bool = false
    private var _isConnected: Bool = false

    public var isConnected: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isConnected
    }

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        self.session = URLSession(configuration: cfg)
    }

    public func buildWebSocketURL() -> URL? {
        var cleaned = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("wss://") {
            cleaned = String(cleaned.dropFirst(6))
        } else if cleaned.hasPrefix("ws://") {
            cleaned = String(cleaned.dropFirst(5))
        } else if cleaned.hasPrefix("https://") {
            cleaned = String(cleaned.dropFirst(8))
        } else if cleaned.hasPrefix("http://") {
            cleaned = String(cleaned.dropFirst(7))
        }
        cleaned = cleaned.split(separator: "/").first.map(String.init) ?? cleaned

        let parts = cleaned.split(separator: ":", maxSplits: 1).map(String.init)
        let hostOnly = parts.first ?? "velcall.com"
        let embeddedPort: Int? = parts.count > 1 ? Int(parts[1]) : nil
        let effectivePort = port ?? embeddedPort

        let scheme = useTLS ? "wss" : "ws"
        let defaultPort = useTLS ? 443 : 80
        let portSegment: String
        if let effectivePort, effectivePort > 0, effectivePort != defaultPort {
            portSegment = ":\(effectivePort)"
        } else {
            portSegment = ""
        }
        let urlStr = "\(scheme)://\(hostOnly)\(portSegment)/app/\(appKey)?protocol=7&client=velcall-ios&version=1.0&flash=false"
        return URL(string: urlStr)
    }

    public func connect(bearerToken: String? = nil, userId: Int? = nil) {
        lock.lock()
        self.bearerToken = bearerToken ?? VelCallAPI.shared.token
        self.currentUserId = userId
        self.manualDisconnect = false
        self.reconnectAttempt = 0
        lock.unlock()

        openSocket()
    }

    private func openSocket() {
        reconnectTask?.cancel()
        reconnectTask = nil
        teardownActiveTasks()
        guard let url = buildWebSocketURL() else { return }

        let task = session.webSocketTask(with: url)
        lock.lock()
        self.wsTask = task
        lock.unlock()

        task.resume()
        startReceiveLoop(for: task)
        startPingLoop(for: task)
    }

    private func startPingLoop(for task: URLSessionWebSocketTask) {
        pingTask = Task.detached(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 35_000_000_000)
                guard !Task.isCancelled, let self else { break }
                self.sendRawJSON(["event": "pusher:ping", "data": [:]], on: task)
            }
        }
    }

    private func startReceiveLoop(for task: URLSessionWebSocketTask) {
        receiveTask = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                do {
                    let message = try await task.receive()
                    switch message {
                    case .string(let text):
                        await self.handleIncomingFrame(text, on: task)
                    case .data(let data):
                        if let text = String(data: data, encoding: .utf8) {
                            await self.handleIncomingFrame(text, on: task)
                        }
                    @unknown default:
                        break
                    }
                } catch {
                    if !Task.isCancelled {
                        self.handleSocketDisconnect(from: task)
                    }
                    break
                }
            }
        }
    }

    private func handleIncomingFrame(_ text: String, on task: URLSessionWebSocketTask) async {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }
        let event = (json["event"] as? String) ?? ""
        let channel = (json["channel"] as? String) ?? ""
        let rawData = json["data"]

        let dataString: String
        if let str = rawData as? String {
            dataString = str
        } else if let obj = rawData,
                  let encoded = try? JSONSerialization.data(withJSONObject: obj),
                  let str = String(data: encoded, encoding: .utf8) {
            dataString = str
        } else {
            dataString = "{}"
        }

        switch event {
        case "pusher:connection_established":
            if let innerData = dataString.data(using: .utf8),
               let inner = try? JSONSerialization.jsonObject(with: innerData) as? [String: Any],
               let sid = inner["socket_id"] as? String, !sid.isEmpty {
                lock.lock()
                self.socketId = sid
                self._isConnected = true
                self.reconnectAttempt = 0
                let uid = self.currentUserId
                let existing = Array(self.subscribedChannels)
                lock.unlock()

                onStateChange?(true)
                await subscribeChannel("messenger.global", on: task)
                if let uid, uid > 0 {
                    await subscribeChannel("private-user.\(uid)", on: task)
                }
                for ch in existing where ch != "messenger.global" {
                    await subscribeChannel(ch, on: task)
                }
            }

        case "pusher:ping":
            sendRawJSON(["event": "pusher:pong", "data": [:]], on: task)

        case "pusher:error":
            if let innerData = dataString.data(using: .utf8),
               let inner = try? JSONSerialization.jsonObject(with: innerData) as? [String: Any],
               let code = inner["code"] as? Int, (4200...4299).contains(code) {
                handleSocketDisconnect(from: task)
            }

        case "pusher_internal:subscription_succeeded", "pusher:subscription_succeeded", "pusher:pong":
            break

        default:
            if !event.isEmpty {
                onEvent?(VelCallSocketEvent(channel: channel, event: event, payloadJSON: dataString))
            }
        }
    }

    public func subscribeConversation(_ conversationId: Int) {
        guard conversationId > 0 else { return }
        let ch = "private-conversation.\(conversationId)"
        lock.lock()
        subscribedChannels.insert(ch)
        let activeTask = wsTask
        let connected = _isConnected
        lock.unlock()

        if connected, let activeTask {
            Task.detached(priority: .utility) { [weak self] in
                await self?.subscribeChannel(ch, on: activeTask)
            }
        }
    }

    public func sendClientTyping(conversationId: Int, isRecording: Bool = false) {
        guard conversationId > 0 else { return }
        let channel = "private-conversation.\(conversationId)"
        // Strictly reject client-* events on messenger.global per Android parity
        guard channel != "messenger.global" else { return }
        lock.lock()
        let activeTask = wsTask
        let connected = _isConnected
        let uid = currentUserId ?? 0
        lock.unlock()
        guard connected, let activeTask else { return }

        let eventName = isRecording ? "client-recording" : "client-typing"
        sendRawJSON([
            "event": eventName,
            "channel": channel,
            "data": [
                "conversation_id": conversationId,
                "user_id": uid,
                "active": true
            ]
        ], on: activeTask)
    }

    private func subscribeChannel(_ channel: String, on task: URLSessionWebSocketTask) async {
        lock.lock()
        subscribedChannels.insert(channel)
        let sid = socketId
        let tok = bearerToken
        lock.unlock()

        if channel.hasPrefix("private-") || channel.hasPrefix("presence-") {
            guard let sid, !sid.isEmpty, let tok, !tok.isEmpty else { return }
            guard let authSig = await authorizePrivateChannel(channel: channel, socketId: sid, token: tok) else {
                return
            }
            sendRawJSON([
                "event": "pusher:subscribe",
                "data": [
                    "channel": channel,
                    "auth": authSig
                ]
            ], on: task)
        } else {
            sendRawJSON([
                "event": "pusher:subscribe",
                "data": ["channel": channel]
            ], on: task)
        }
    }

    private func authorizePrivateChannel(channel: String, socketId: String, token: String) async -> String? {
        guard let url = URL(string: "https://velcall.com/api/broadcasting/auth") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("velcall", forHTTPHeaderField: "X-App-Brand")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        var comps = URLComponents()
        comps.queryItems = [
            URLQueryItem(name: "socket_id", value: socketId),
            URLQueryItem(name: "channel_name", value: channel)
        ]
        req.httpBody = comps.percentEncodedQuery?.data(using: .utf8)

        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let auth = json["auth"] as? String else {
            return nil
        }
        return auth
    }

    private func sendRawJSON(_ dict: [String: Any], on task: URLSessionWebSocketTask) {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let str = String(data: data, encoding: .utf8) else { return }
        task.send(.string(str)) { _ in }
    }

    private func handleSocketDisconnect(from failingTask: URLSessionWebSocketTask? = nil) {
        lock.lock()
        if let failingTask, let current = wsTask, failingTask !== current {
            lock.unlock()
            return
        }
        let wasConnected = _isConnected
        _isConnected = false
        socketId = nil
        let shouldReconnect = !manualDisconnect
        let attempt = reconnectAttempt
        if shouldReconnect {
            reconnectAttempt += 1
        }
        lock.unlock()

        if wasConnected {
            onStateChange?(false)
        }
        guard shouldReconnect, attempt < 10 else { return }

        let scheduleMs: [UInt64] = [350, 900, 1800, 3500, 7000, 14000, 25000, 30000, 30000, 30000]
        let baseMs = scheduleMs[min(attempt, scheduleMs.count - 1)]
        let jitterMs = UInt64.random(in: 0...250)
        let delayNs = (baseMs + jitterMs) * 1_000_000

        reconnectTask?.cancel()
        reconnectTask = Task.detached(priority: .utility) { [weak self] in
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled else { return }
            self?.openSocket()
        }
    }

    private func teardownActiveTasks() {
        pingTask?.cancel()
        pingTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        lock.lock()
        let old = wsTask
        wsTask = nil
        _isConnected = false
        socketId = nil
        lock.unlock()
        old?.cancel(with: .goingAway, reason: nil)
    }

    public func disconnect() {
        lock.lock()
        manualDisconnect = true
        subscribedChannels.removeAll()
        lock.unlock()
        reconnectTask?.cancel()
        reconnectTask = nil
        teardownActiveTasks()
        onStateChange?(false)
    }
}
