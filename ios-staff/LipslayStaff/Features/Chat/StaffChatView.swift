import SwiftUI
import PhotosUI
import Photos
import Contacts
import UniformTypeIdentifiers
import AVFoundation
import AVKit
import CoreLocation
import LocalAuthentication
import CryptoKit

// MARK: - Soketi Pusher-Compatible Realtime Chat WebSocket Client

extension Notification.Name {
    static let staffSoketiChatEventReceived = Notification.Name("lipslay.staff.soketi.chat.event")
}

@MainActor
final class StaffSoketiRealtimeClient: ObservableObject {
    static let shared = StaffSoketiRealtimeClient()

    @Published private(set) var isConnected: Bool = false
    @Published private(set) var eventTick: Int = 0

    var adaptivePollNanoseconds: UInt64 {
        isConnected ? 15_000_000_000 : 3_500_000_000
    }

    private var webSocketTask: URLSessionWebSocketTask?
    private var socketId: String = ""
    private var subscribedChannels: Set<String> = []
    private var pendingChannels: Set<String> = []
    private var pingTask: Task<Void, Never>?
    private var receiveTask: Task<Void, Never>?
    private var isConnecting: Bool = false

    private var wsHost: String = "sockets.lipslay.ae"
    private var wsPort: Int = 443
    private var appKey: String = "lipslay-prod-key"
    private var configResolved: Bool = false

    private init() {
        NotificationCenter.default.addObserver(
            forName: .staffSessionWillLogout,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.disconnect()
            }
        }
        NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.disconnect()
            }
        }
        NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                if StaffSessionStore.shared.isLoggedIn && StaffSessionStore.shared.userId > 0 {
                    await self?.connectIfNeeded()
                }
            }
        }
    }

    func connectIfNeeded() async {
        guard StaffApiClient.isAppInForeground,
              StaffSessionStore.shared.isLoggedIn,
              StaffSessionStore.shared.userId > 0,
              let token = StaffSessionStore.shared.token,
              !token.isEmpty,
              !isConnected,
              !isConnecting else { return }

        isConnecting = true
        defer { isConnecting = false }

        if !configResolved {
            if let cfg = try? await StaffAPIClient.shared.get("app-config") {
                let d = cfg.dict("data") ?? cfg
                let pusher = d.dict("pusher") ?? d.dict("soketi") ?? d.dict("realtime") ?? d
                let key = pusher.string("key", fallback: pusher.string("pusher_key"))
                let host = pusher.string("host", fallback: pusher.string("ws_host"))
                let port = pusher.int("port", fallback: 443)
                if !key.isEmpty { appKey = key }
                if !host.isEmpty { wsHost = host }
                if port > 0 { wsPort = port }
                configResolved = true
            }
        }

        let urlString = "wss://\(wsHost):\(wsPort)/app/\(appKey)?protocol=7&client=ios-staff&version=\(StaffConfig.versionName)&flash=false"
        guard let url = URL(string: urlString) else { return }

        let session = URLSession(configuration: .default)
        let task = session.webSocketTask(with: url)
        webSocketTask = task
        task.resume()

        let uid = StaffSessionStore.shared.userId
        if uid > 0 {
            pendingChannels.insert("private-chat.user.\(uid)")
            pendingChannels.insert("private-App.Models.User.\(uid)")
        }

        receiveTask?.cancel()
        receiveTask = Task { [weak self] in
            await self?.listenLoop()
        }

        pingTask?.cancel()
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 25_000_000_000)
                if Task.isCancelled { break }
                await self?.sendJSON(["event": "pusher:ping", "data": [:]])
            }
        }
    }

    func subscribeConversation(conversationId: Int, uuid: String = "") {
        let normalizedUuid = uuid.trimmingCharacters(in: .whitespacesAndNewlines)
        var channelsToSubscribe: [String] = []
        if conversationId > 0 {
            channelsToSubscribe.append("private-chat.conversation.\(conversationId)")
        }
        if !normalizedUuid.isEmpty {
            channelsToSubscribe.append("private-messenger.conversation.\(normalizedUuid)")
            if Int(normalizedUuid) == nil {
                channelsToSubscribe.append("private-chat.conversation.\(normalizedUuid)")
            }
        }
        for ch in channelsToSubscribe {
            pendingChannels.insert(ch)
            if isConnected && !socketId.isEmpty {
                Task { await authorizeAndSubscribe(channel: ch) }
            }
        }
    }

    func disconnect() {
        pingTask?.cancel()
        pingTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
        isConnected = false
        socketId = ""
        subscribedChannels.removeAll()
    }

    private func listenLoop() async {
        while !Task.isCancelled, let task = webSocketTask {
            do {
                let message = try await task.receive()
                switch message {
                case .string(let text):
                    await handleIncomingFrame(text)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) {
                        await handleIncomingFrame(text)
                    }
                @unknown default:
                    break
                }
            } catch {
                isConnected = false
                socketId = ""
                subscribedChannels.removeAll()
                break
            }
        }
    }

    private func handleIncomingFrame(_ text: String) async {
        guard let data = text.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }

        let event = json.string("event")
        if event == "pusher:connection_established" {
            if let dataStr = json["data"] as? String,
               let innerData = dataStr.data(using: .utf8),
               let inner = (try? JSONSerialization.jsonObject(with: innerData)) as? [String: Any] {
                socketId = inner.string("socket_id")
            } else if let inner = json["data"] as? [String: Any] {
                socketId = inner.string("socket_id")
            }
            if !socketId.isEmpty {
                isConnected = true
                eventTick &+= 1
                let uid = StaffSessionStore.shared.userId
                if uid > 0 {
                    pendingChannels.insert("private-chat.user.\(uid)")
                    pendingChannels.insert("private-App.Models.User.\(uid)")
                }
                for ch in pendingChannels {
                    await authorizeAndSubscribe(channel: ch)
                }
            }
        } else if !event.hasPrefix("pusher:") && !event.hasPrefix("pusher_internal:") {
            var payloadDict: [String: Any] = ["event": event, "channel": json.string("channel")]
            if let dataStr = json["data"] as? String,
               let innerData = dataStr.data(using: .utf8),
               let inner = (try? JSONSerialization.jsonObject(with: innerData)) as? [String: Any] {
                payloadDict["payload"] = inner
            } else if let inner = json["data"] as? [String: Any] {
                payloadDict["payload"] = inner
            }
            eventTick &+= 1
            NotificationCenter.default.post(name: .staffSoketiChatEventReceived, object: nil, userInfo: payloadDict)
        }
    }

    private func authorizeAndSubscribe(channel: String) async {
        guard !socketId.isEmpty, !subscribedChannels.contains(channel) else { return }
        guard let authRes = try? await StaffAPIClient.shared.post("broadcasting/auth", body: [
            "socket_id": socketId,
            "channel_name": channel
        ]) else { return }

        let authToken = authRes.string("auth", fallback: authRes.dict("data")?.string("auth") ?? "")
        guard !authToken.isEmpty else { return }

        subscribedChannels.insert(channel)
        var subData: [String: Any] = [
            "channel": channel,
            "auth": authToken
        ]
        let channelData = authRes.string("channel_data")
        if !channelData.isEmpty {
            subData["channel_data"] = channelData
        }
        await sendJSON([
            "event": "pusher:subscribe",
            "data": subData
        ])
    }

    private func sendJSON(_ object: [String: Any]) async {
        guard let task = webSocketTask,
              let data = try? JSONSerialization.data(withJSONObject: object),
              let str = String(data: data, encoding: .utf8) else { return }
        try? await task.send(.string(str))
    }
}

// MARK: - Metered Voice Note Recorder (Live Decibel Waveform)

@MainActor
final class StaffVoiceNoteRecorder: NSObject, ObservableObject {
    static let shared = StaffVoiceNoteRecorder()

    @Published var liveWaveformLevels: [CGFloat] = Array(repeating: 6.0, count: 18)

    private var recorder: AVAudioRecorder?
    private var meterTask: Task<Void, Never>?
    private(set) var currentFileURL: URL?

    func beginRecording() {
        let session = AVAudioSession.sharedInstance()
        if session.recordPermission == .undetermined {
            AVAudioApplication.requestRecordPermission { _ in }
        }
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
            let fileURL = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("staff_voice_\(Int(Date().timeIntervalSince1970)).m4a")
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 22050,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]
            let rec = try AVAudioRecorder(url: fileURL, settings: settings)
            rec.isMeteringEnabled = true
            rec.prepareToRecord()
            rec.record()
            recorder = rec
            currentFileURL = fileURL
            startMeteringLoop()
        } catch {
            recorder = nil
            currentFileURL = nil
        }
    }

    private func startMeteringLoop() {
        meterTask?.cancel()
        meterTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 90_000_000)
                guard let self, let rec = self.recorder else { break }
                if rec.isRecording {
                    rec.updateMeters()
                    let db = rec.averagePower(forChannel: 0) // -160 .. 0 dB
                    let clamped = max(-52.0, min(0.0, Double(db)))
                    let normalized = (clamped + 52.0) / 52.0 // 0.0 .. 1.0
                    let barHeight = CGFloat(5.0 + normalized * 21.0)
                    var next = self.liveWaveformLevels
                    if !next.isEmpty { next.removeFirst() }
                    next.append(barHeight)
                    self.liveWaveformLevels = next
                }
            }
        }
    }

    func pauseOrResume(paused: Bool) {
        if paused {
            recorder?.pause()
        } else {
            recorder?.record()
        }
    }

    func cancelRecording() {
        meterTask?.cancel()
        meterTask = nil
        recorder?.stop()
        recorder = nil
        if let url = currentFileURL {
            try? FileManager.default.removeItem(at: url)
        }
        currentFileURL = nil
        liveWaveformLevels = Array(repeating: 6.0, count: 18)
    }

    func finishRecording() -> Data? {
        meterTask?.cancel()
        meterTask = nil
        recorder?.stop()
        recorder = nil
        liveWaveformLevels = Array(repeating: 6.0, count: 18)
        guard let url = currentFileURL else { return nil }
        let data = try? Data(contentsOf: url)
        try? FileManager.default.removeItem(at: url)
        currentFileURL = nil
        if let d = data, d.count > 256 {
            return d
        }
        return nil
    }
}

// MARK: - Models & Resolution Helper (1:1 Parity with Android :core-chat LOCK-130..LOCK-163)

struct StaffLightboxItem: Identifiable {
    let id = UUID()
    let url: String
    let title: String
}

struct StaffChatConversationItem: Identifiable, Hashable {
    let id: String
    let conversationId: Int
    let uuid: String
    var title: String
    var subtitle: String
    let avatar: String
    let time: String
    var unread: Int
    let isGroup: Bool
    let isBroadcast: Bool
    let isOnline: Bool
    let peerPhone: String
    let peerRole: String
    let bookingId: Int
    var isPinned: Bool
    var isMuted: Bool
    var customTag: String
    var lastMessageSenderId: Int = 0
    var peerUserId: Int = 0

    var isDirect: Bool {
        !isGroup && !isBroadcast && bookingId == 0
    }

    private static let blockedTestNames: [String] = [
        "walk-in customer", "captain driver e2e", "mudasir e2e", "free caller nonbuyer",
        "lock113 sync customer", "customer 3", "test customer", "verification client"
    ]

    func isAllowedForStaffViewer(myUserId: Int = 0, myName: String = "", myPhone: String = "") -> Bool {
        let lowerTitle = title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if Self.blockedTestNames.contains(where: { lowerTitle.contains($0) }) {
            return false
        }
        let lowerSub = subtitle.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if lowerTitle.hasPrefix("website guest #") && (lowerSub.isEmpty || lowerSub.contains("tap to view") || lowerSub.contains("tap to start")) {
            return false
        }
        if lowerSub.contains("📲 whatsapp cta click") {
            return false
        }
        let myId = myUserId > 0 ? myUserId : StaffSessionStore.shared.userId
        if myId > 0 && peerUserId == myId && !isGroup && !isBroadcast {
            return false
        }
        if !myName.isEmpty && lowerTitle == myName.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) && !isGroup && !isBroadcast {
            return false
        }
        return true
    }

    static func parse(_ dict: [String: Any]) -> StaffChatConversationItem {
        let convId = dict.int("id") > 0 ? dict.int("id") : dict.int("conversation_id")
        let rawUuid = dict.string("uuid").isEmpty ? dict.string("conversation_uuid") : dict.string("uuid")
        let resolvedUuid = rawUuid.isEmpty ? (convId > 0 ? "\(convId)" : UUID().uuidString) : rawUuid
        let uniqueId = convId > 0 ? "conv_\(convId)" : "uuid_\(resolvedUuid)"

        let peer = dict.dict("peer")
        let customer = dict.dict("customer")
        let provider = dict.dict("provider")
        let providerStaff = provider?.dict("staff")
        let booking = dict.dict("booking")

        var resolvedTitle = peer?.string("name") ?? ""
        if resolvedTitle.isEmpty {
            resolvedTitle = dict.string("peer_name", fallback: dict.string("title", fallback: dict.string("name", fallback: dict.string("participant_name"))))
        }
        if resolvedTitle.isEmpty {
            resolvedTitle = customer?.string("name") ?? booking?.string("customer_name") ?? ""
        }
        if resolvedTitle.isEmpty {
            resolvedTitle = providerStaff?.string("name") ?? provider?.string("name") ?? ""
        }
        if resolvedTitle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "google" {
            resolvedTitle = "Lipslay Reception"
        }
        if resolvedTitle.isEmpty {
            resolvedTitle = "Client / Team Chat"
        }

        if let customAlias = UserDefaults.standard.string(forKey: "staff_chat_alias_\(uniqueId)"), !customAlias.isEmpty {
            resolvedTitle = customAlias
        }

        var resolvedAvatar = peer?.string("avatar", fallback: peer?.string("image") ?? "") ?? ""
        if resolvedAvatar.isEmpty {
            resolvedAvatar = dict.string("avatar", fallback: dict.string("participant_avatar"))
        }
        if resolvedAvatar.isEmpty {
            resolvedAvatar = customer?.string("avatar", fallback: customer?.string("image") ?? "") ?? ""
        }
        if resolvedAvatar.isEmpty {
            resolvedAvatar = providerStaff?.string("avatar") ?? provider?.string("avatar") ?? ""
        }

        var lastMsgText = ""
        var lastMsgTime = ""
        var lastSenderId = dict.int("last_sender_id")
        if let lastMsgDict = dict.dict("last_message") {
            if lastSenderId == 0 {
                lastSenderId = lastMsgDict.int("sender_id") > 0 ? lastMsgDict.int("sender_id") : (lastMsgDict.dict("sender")?.int("id") ?? 0)
            }
            let msgType = lastMsgDict.string("type", fallback: "text").lowercased()
            let rawText = lastMsgDict.string("message", fallback: lastMsgDict.string("body", fallback: lastMsgDict.string("content")))
            if !rawText.isEmpty {
                lastMsgText = rawText
            } else if msgType == "image" || msgType == "photo" {
                lastMsgText = "📷 Photo"
            } else if msgType == "video" {
                lastMsgText = "🎬 Video"
            } else if msgType == "audio" || msgType == "voice" {
                lastMsgText = "🎤 Voice message"
            } else if msgType == "location" {
                lastMsgText = "📍 Live Location"
            } else if !lastMsgDict.dictArray("attachments").isEmpty {
                lastMsgText = "📎 Attachment"
            }
            lastMsgTime = lastMsgDict.string("created_at_human", fallback: lastMsgDict.string("time", fallback: lastMsgDict.string("created_at")))
        } else {
            lastMsgText = dict.string("last_message", fallback: dict.string("last_message_preview", fallback: dict.string("snippet")))
        }
        if lastMsgText.isEmpty {
            lastMsgText = "Tap to view messages"
        } else if lastMsgText.contains("*BOOKING CONFIRMED*") || (lastMsgText.contains("Order #") && lastMsgText.contains("Service:")) {
            lastMsgText = "📅 Booking Confirmed"
        } else {
            lastMsgText = lastMsgText.replacingOccurrences(of: "*", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if lastMsgTime.isEmpty {
            lastMsgTime = dict.string("updated_at_human", fallback: dict.string("last_message_at", fallback: dict.string("updated_at")))
        }
        if lastMsgTime.count > 16 {
            lastMsgTime = String(lastMsgTime.prefix(16)).replacingOccurrences(of: "T", with: " ")
        }

        var role = dict.string("type", fallback: peer?.string("role") ?? "").lowercased()
        if role.isEmpty {
            if dict.int("driver_id") > 0 || resolvedTitle.lowercased().contains("driver") {
                role = "driver"
            } else if dict.int("booking_id") > 0 || booking != nil {
                role = "booking"
            } else {
                role = "customer"
            }
        }
        let rawPhone = dict.string("phone", fallback: peer?.string("phone", fallback: customer?.string("phone") ?? "") ?? "")
        let maskedPhone = role.contains("driver") ? rawPhone : StaffPhoneMasker.mask(rawPhone)
        let unreadCount = dict.int("unread_count") > 0 ? dict.int("unread_count") : dict.int("unread")
        let isGroup = dict.bool("is_group") || role == "group"
        let isBroadcast = dict.bool("is_broadcast") || role == "broadcast"
        let isOnline = dict.bool("is_online") || (peer?.bool("is_online") ?? false)
        let bookingId = dict.int("booking_id") > 0 ? dict.int("booking_id") : (booking?.int("id") ?? dict.int("order_id"))
        let isPinned = dict.bool("is_pinned") || UserDefaults.standard.bool(forKey: "staff_chat_pin_\(uniqueId)")
        let isMuted = dict.bool("is_muted") || UserDefaults.standard.bool(forKey: "staff_chat_mute_\(uniqueId)")
        let customTag = UserDefaults.standard.string(forKey: "staff_chat_tag_\(uniqueId)") ?? dict.string("tag")
        let peerUid = peer?.int("id") ?? customer?.int("id") ?? dict.int("peer_id")

        return StaffChatConversationItem(
            id: uniqueId,
            conversationId: convId,
            uuid: resolvedUuid,
            title: resolvedTitle,
            subtitle: lastMsgText,
            avatar: resolvedAvatar,
            time: lastMsgTime,
            unread: unreadCount,
            isGroup: isGroup,
            isBroadcast: isBroadcast,
            isOnline: isOnline,
            peerPhone: maskedPhone,
            peerRole: role,
            bookingId: bookingId,
            isPinned: isPinned,
            isMuted: isMuted,
            customTag: customTag,
            lastMessageSenderId: lastSenderId,
            peerUserId: peerUid
        )
    }
}

struct StaffChatMessageItem: Identifiable, Hashable {
    let id: Int
    let uuid: String
    let senderId: Int
    let senderName: String
    var body: String
    let type: String
    let mediaUrl: String
    let time: String
    let createdAtISO: String
    let dateBucketLabel: String
    let isMe: Bool
    var reactions: [String]
    let replyToSnippet: String
    var isStarred: Bool
    var isViewOnce: Bool = false
    var isViewOnceOpened: Bool = false
    var isDelivered: Bool = false
    var isRead: Bool = false
    var isEdited: Bool = false
    var isDeleted: Bool = false
    var isFailed: Bool = false
    var pendingReplyToId: Int? = nil
    var createdAtEpoch: TimeInterval = 0
    var pollQuestion: String = ""
    var pollOptions: [String] = []
    var pollAllowMultiple: Bool = false
    var pollVotes: [Int: Int] = [:]
    var pollMyVotes: Set<Int> = []

    var uuidOrId: String {
        !uuid.isEmpty ? uuid : "\(id)"
    }

    var isPollMessage: Bool {
        type == "poll" || !pollOptions.isEmpty || body.hasPrefix("📊 Poll:")
    }

    var canEditWithin15Min: Bool {
        guard isMe, !isDeleted, type == "text", !isStructuredBookingCard else { return false }
        if createdAtEpoch <= 0 { return true }
        return Date().timeIntervalSince1970 - createdAtEpoch <= 900
    }

    var isMissedCallBubble: Bool {
        type.contains("missed_call") || body.localizedCaseInsensitiveContains("missed audio call") || body.localizedCaseInsensitiveContains("missed video call") || body.localizedCaseInsensitiveContains("missed call")
    }

    var isStructuredBookingCard: Bool {
        body.contains("*BOOKING CONFIRMED*") || (body.contains("Order #") && body.contains("Service:"))
    }

    static func parse(_ dict: [String: Any], currentUserId: Int) -> StaffChatMessageItem {
        let senderObj = dict.dict("sender") ?? dict.dict("user")
        let senderId = dict.int("sender_id") > 0 ? dict.int("sender_id") : (dict.int("user_id") > 0 ? dict.int("user_id") : (senderObj?.int("id") ?? 0))
        let senderName = dict.string("sender_name", fallback: senderObj?.string("name") ?? "")
        let rawUuid = dict.string("uuid", fallback: dict.string("message_uuid"))
        let isDeletedFlag = dict.bool("is_deleted") || !dict.string("deleted_at").isEmpty
        var body = dict.string("body", fallback: dict.string("message", fallback: dict.string("text", fallback: dict.string("content"))))
        if isDeletedFlag {
            body = "🚫 This message was deleted"
        }
        let type = dict.string("type", fallback: "text").lowercased()
        let createdRaw = dict.string("created_at", fallback: dict.string("created_at_human", fallback: dict.string("time")))

        let rawId = dict.int("id")
        let id: Int
        if rawId > 0 {
            id = rawId
        } else {
            var hasher = Hasher()
            hasher.combine(rawUuid)
            hasher.combine(senderId)
            hasher.combine(createdRaw)
            hasher.combine(body)
            let h = hasher.finalize()
            let positive = h == Int.min ? 0 : abs(h)
            id = (positive % 900_000_000) + 100_000
        }

        let effectiveCurrentId = currentUserId > 0 ? currentUserId : StaffSessionStore.shared.userId
        let isMeFlag: Bool
        if dict.bool("is_me") || dict.bool("is_sender") {
            isMeFlag = true
        } else if effectiveCurrentId > 0 && senderId > 0 {
            isMeFlag = (senderId == effectiveCurrentId)
        } else if senderId == 0 {
            isMeFlag = dict.string("sender_type").lowercased() == "staff"
        } else {
            isMeFlag = false
        }

        var mediaUrl = dict.string("media_url", fallback: dict.string("attachment_url", fallback: dict.string("image_url", fallback: dict.string("file_url"))))
        if mediaUrl.isEmpty, let firstAtt = dict.dictArray("attachments").first {
            mediaUrl = firstAtt.string("url", fallback: firstAtt.string("file_url", fallback: firstAtt.string("path")))
        }

        let (parsedEpoch, dateBucket, shortClock) = Self.parseTimestamps(createdRaw: createdRaw, humanFallback: dict.string("created_at_human", fallback: dict.string("time")))

        var parsedReactions: [String] = []
        for r in dict.dictArray("reactions") {
            let emoji = r.string("reaction", fallback: r.string("emoji"))
            if !emoji.isEmpty && !parsedReactions.contains(emoji) {
                parsedReactions.append(emoji)
            }
        }

        var replySnippet = ""
        if let replyObj = dict.dict("reply_to") ?? dict.dict("parent_message") {
            replySnippet = replyObj.string("body", fallback: replyObj.string("message"))
        } else {
            replySnippet = dict.string("reply_to_body", fallback: dict.string("reply_preview"))
        }

        let viewOnceFlag = dict.bool("is_view_once")
            || dict.bool("view_once")
            || (dict.dict("meta")?.bool("is_view_once") ?? false)
        let viewOnceOpened = dict.bool("view_once_opened")
            || dict.bool("is_viewed")
            || !dict.string("viewed_at").isEmpty

        let statusStr = dict.string("status").lowercased()
        let readFlag = dict.bool("is_read") || !dict.string("read_at").isEmpty || statusStr == "read" || statusStr == "seen"
        let deliveredFlag = readFlag || dict.bool("is_delivered") || !dict.string("delivered_at").isEmpty || statusStr == "delivered"
        let editedFlag = dict.bool("is_edited") || !dict.string("edited_at").isEmpty

        let metaDict = dict.dict("meta")
        let pollDict = dict.dict("poll")
        let isPollRaw = type == "poll"
            || metaDict?.string("type").lowercased() == "poll"
            || pollDict != nil
            || body.hasPrefix("📊 Poll:")

        var parsedPollQuestion = ""
        var parsedPollOptions: [String] = []
        var parsedPollAllowMultiple = false
        var parsedPollVotes: [Int: Int] = [:]
        var parsedPollMyVotes: Set<Int> = []

        if isPollRaw {
            parsedPollAllowMultiple = dict.bool("allow_multiple")
                || (metaDict?.bool("allow_multiple") ?? false)
                || (pollDict?.bool("allow_multiple") ?? false)

            parsedPollQuestion = dict.string(
                "question",
                fallback: metaDict?.string("question", fallback: pollDict?.string("question") ?? "") ?? ""
            )

            let rawStringOpts = (dict["options"] as? [String])
                ?? (metaDict?["options"] as? [String])
                ?? (pollDict?["options"] as? [String])
            if let sOpts = rawStringOpts, !sOpts.isEmpty {
                parsedPollOptions = sOpts
            } else {
                let dictOpts = dict.dictArray("options").isEmpty
                    ? ((metaDict?.dictArray("options").isEmpty == false ? metaDict?.dictArray("options") : pollDict?.dictArray("options")) ?? [])
                    : dict.dictArray("options")
                for (idx, optDict) in dictOpts.enumerated() {
                    let txt = optDict.string("text", fallback: optDict.string("option", fallback: optDict.string("title", fallback: optDict.string("label"))))
                    if !txt.isEmpty {
                        parsedPollOptions.append(txt)
                        let vCount = optDict.int("votes_count", fallback: optDict.int("votes", fallback: optDict.int("count")))
                        if vCount > 0 { parsedPollVotes[idx] = vCount }
                        if optDict.bool("is_voted") || optDict.bool("voted") {
                            parsedPollMyVotes.insert(idx)
                        }
                    }
                }
            }

            if let voteArr = (dict["votes"] as? [Int]) ?? (metaDict?["votes"] as? [Int]) ?? (pollDict?["votes"] as? [Int]) {
                for (idx, cnt) in voteArr.enumerated() {
                    parsedPollVotes[idx] = max(0, cnt)
                }
            } else if let voteDict = dict.dict("vote_counts") ?? metaDict?.dict("vote_counts") ?? pollDict?.dict("vote_counts") {
                for (k, v) in voteDict {
                    if let idx = Int(k), let cnt = v as? Int {
                        parsedPollVotes[idx] = max(0, cnt)
                    }
                }
            }

            if let myArr = (dict["my_votes"] as? [Int]) ?? (dict["user_votes"] as? [Int]) ?? (pollDict?["my_votes"] as? [Int]) {
                parsedPollMyVotes.formUnion(myArr)
            }

            if parsedPollOptions.isEmpty && body.hasPrefix("📊 Poll:") {
                let lines = body.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                if let first = lines.first, parsedPollQuestion.isEmpty {
                    parsedPollQuestion = first.replacingOccurrences(of: "📊 Poll:", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                }
                for line in lines.dropFirst() {
                    if let dotRange = line.range(of: ". "), let num = Int(line[..<dotRange.lowerBound]), num > 0 {
                        let optText = String(line[dotRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !optText.isEmpty { parsedPollOptions.append(optText) }
                    }
                }
            }
        }

        return StaffChatMessageItem(
            id: id,
            uuid: rawUuid,
            senderId: senderId,
            senderName: senderName,
            body: body,
            type: isPollRaw ? "poll" : type,
            mediaUrl: mediaUrl,
            time: shortClock,
            createdAtISO: createdRaw,
            dateBucketLabel: dateBucket,
            isMe: isMeFlag,
            reactions: parsedReactions,
            replyToSnippet: replySnippet,
            isStarred: dict.bool("is_starred"),
            isViewOnce: viewOnceFlag,
            isViewOnceOpened: viewOnceOpened,
            isDelivered: deliveredFlag,
            isRead: readFlag,
            isEdited: editedFlag,
            isDeleted: isDeletedFlag,
            createdAtEpoch: parsedEpoch,
            pollQuestion: parsedPollQuestion,
            pollOptions: parsedPollOptions,
            pollAllowMultiple: parsedPollAllowMultiple,
            pollVotes: parsedPollVotes,
            pollMyVotes: parsedPollMyVotes
        )
    }

    private static func parseTimestamps(createdRaw: String, humanFallback: String) -> (TimeInterval, String, String) {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var date = iso.date(from: createdRaw)
        if date == nil {
            let isoBasic = ISO8601DateFormatter()
            date = isoBasic.date(from: createdRaw)
        }
        if date == nil {
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = "yyyy-MM-dd HH:mm:ss"
            date = df.date(from: String(createdRaw.prefix(19)).replacingOccurrences(of: "T", with: " "))
        }
        if let d = date {
            let cal = Calendar.current
            let bucket: String
            if cal.isDateInToday(d) {
                bucket = "Today"
            } else if cal.isDateInYesterday(d) {
                bucket = "Yesterday"
            } else {
                let bdf = DateFormatter()
                bdf.dateFormat = "EEE, d MMM yyyy"
                bucket = bdf.string(from: d)
            }
            let tf = DateFormatter()
            tf.dateFormat = "HH:mm"
            return (d.timeIntervalSince1970, bucket, tf.string(from: d))
        }
        var clock = humanFallback.isEmpty ? createdRaw : humanFallback
        if clock.count > 16 {
            clock = String(clock.suffix(8))
        }
        return (0, "Today", clock)
    }
}

enum StaffChatResolution {
    static func openDirectChat(
        targetUserId: Int,
        fallbackTitle: String = "Contact",
        fallbackPhone: String = "",
        role: String = "customer",
        orderId: Int? = nil
    ) async -> StaffChatConversationItem {
        await resolveUserConversation(
            userId: targetUserId,
            fallbackTitle: fallbackTitle,
            fallbackPhone: fallbackPhone,
            role: role,
            orderId: orderId
        )
    }

    static func openDirectChat(
        userId: Int,
        name: String = "Contact",
        phone: String = "",
        role: String = "customer",
        orderId: Int? = nil
    ) async -> StaffChatConversationItem {
        await resolveUserConversation(
            userId: userId,
            fallbackTitle: name,
            fallbackPhone: phone,
            role: role,
            orderId: orderId
        )
    }

    static func resolveOrderConversation(orderId: Int, fallbackTitle: String, fallbackPhone: String = "") async -> StaffChatConversationItem {
        let maskedPhone = StaffPhoneMasker.mask(fallbackPhone)
        if let res = try? await StaffAPIClient.shared.post("messenger/open-order", body: ["order_id": orderId]) {
            let d = res.dict("data") ?? res.dict("conversation") ?? res
            let convId = d.int("id") > 0 ? d.int("id") : d.int("conversation_id")
            let uuid = d.string("uuid", fallback: d.string("conversation_uuid"))
            let online = d.bool("is_online") || (d.dict("peer")?.bool("is_online") ?? false)
            if convId > 0 || !uuid.isEmpty {
                return StaffChatConversationItem(
                    id: convId > 0 ? "conv_\(convId)" : "uuid_\(uuid)",
                    conversationId: convId,
                    uuid: uuid.isEmpty ? "\(convId)" : uuid,
                    title: d.dict("peer")?.string("name", fallback: d.string("title", fallback: fallbackTitle)) ?? fallbackTitle,
                    subtitle: "Order #\(orderId)",
                    avatar: d.string("avatar", fallback: d.dict("peer")?.string("avatar") ?? ""),
                    time: "Now",
                    unread: 0,
                    isGroup: false,
                    isBroadcast: false,
                    isOnline: online,
                    peerPhone: maskedPhone,
                    peerRole: "customer",
                    bookingId: orderId,
                    isPinned: false,
                    isMuted: false,
                    customTag: "",
                    peerUserId: d.dict("peer")?.int("id") ?? d.int("peer_id")
                )
            }
        }
        if let res = try? await StaffAPIClient.shared.post("v1/chat/conversations", body: ["booking_id": orderId, "order_id": orderId]) {
            let d = res.dict("data") ?? res.dict("conversation") ?? res
            let convId = d.int("id") > 0 ? d.int("id") : d.int("conversation_id")
            let uuid = d.string("uuid", fallback: convId > 0 ? "\(convId)" : "")
            let online = d.bool("is_online") || (d.dict("peer")?.bool("is_online") ?? false)
            if convId > 0 || !uuid.isEmpty {
                return StaffChatConversationItem(
                    id: convId > 0 ? "conv_\(convId)" : "uuid_\(uuid)",
                    conversationId: convId,
                    uuid: uuid,
                    title: d.string("title", fallback: fallbackTitle),
                    subtitle: "Order #\(orderId)",
                    avatar: d.string("avatar"),
                    time: "Now",
                    unread: 0,
                    isGroup: false,
                    isBroadcast: false,
                    isOnline: online,
                    peerPhone: maskedPhone,
                    peerRole: "customer",
                    bookingId: orderId,
                    isPinned: false,
                    isMuted: false,
                    customTag: "",
                    peerUserId: d.dict("peer")?.int("id") ?? d.int("peer_id")
                )
            }
        }
        return StaffChatConversationItem(
            id: "order_\(orderId)",
            conversationId: orderId,
            uuid: "\(orderId)",
            title: fallbackTitle,
            subtitle: "Order #\(orderId)",
            avatar: "",
            time: "Now",
            unread: 0,
            isGroup: false,
            isBroadcast: false,
            isOnline: false,
            peerPhone: maskedPhone,
            peerRole: "customer",
            bookingId: orderId,
            isPinned: false,
            isMuted: false,
            customTag: ""
        )
    }

    static func resolveUserConversation(
        userId: Int,
        fallbackTitle: String,
        fallbackPhone: String = "",
        role: String = "driver",
        orderId: Int? = nil
    ) async -> StaffChatConversationItem {
        let safePhone = role.lowercased().contains("driver") ? fallbackPhone : StaffPhoneMasker.mask(fallbackPhone)
        if userId > 0 {
            var body: [String: Any] = ["user_id": userId]
            if let oid = orderId, oid > 0 { body["order_id"] = oid }
            if let res = try? await StaffAPIClient.shared.post("messenger/open-user", body: body) {
                let d = res.dict("data") ?? res.dict("conversation") ?? res
                let convId = d.int("id") > 0 ? d.int("id") : d.int("conversation_id")
                let uuid = d.string("uuid", fallback: d.string("conversation_uuid"))
                let online = d.bool("is_online") || (d.dict("peer")?.bool("is_online") ?? false)
                if convId > 0 || !uuid.isEmpty {
                    return StaffChatConversationItem(
                        id: convId > 0 ? "conv_\(convId)" : "uuid_\(uuid)",
                        conversationId: convId,
                        uuid: uuid.isEmpty ? "\(convId)" : uuid,
                        title: d.dict("peer")?.string("name", fallback: d.string("title", fallback: fallbackTitle)) ?? fallbackTitle,
                        subtitle: role.capitalized,
                        avatar: d.string("avatar", fallback: d.dict("peer")?.string("avatar") ?? ""),
                        time: "Now",
                        unread: 0,
                        isGroup: false,
                        isBroadcast: false,
                        isOnline: online,
                        peerPhone: safePhone,
                        peerRole: role,
                        bookingId: orderId ?? 0,
                        isPinned: false,
                        isMuted: false,
                        customTag: "",
                        peerUserId: userId
                    )
                }
            }
        }
        if let oid = orderId, oid > 0 {
            let target = role.lowercased().contains("driver") ? "driver" : "customer"
            if let res = try? await StaffAPIClient.shared.post("messenger/open-job", body: ["order_id": oid, "target": target]) {
                let d = res.dict("data") ?? res.dict("conversation") ?? res
                let convId = d.int("id") > 0 ? d.int("id") : d.int("conversation_id")
                let uuid = d.string("uuid", fallback: d.string("conversation_uuid"))
                let online = d.bool("is_online") || (d.dict("peer")?.bool("is_online") ?? false)
                if convId > 0 || !uuid.isEmpty {
                    return StaffChatConversationItem(
                        id: convId > 0 ? "conv_\(convId)" : "uuid_\(uuid)",
                        conversationId: convId,
                        uuid: uuid.isEmpty ? "\(convId)" : uuid,
                        title: d.dict("peer")?.string("name", fallback: d.string("title", fallback: fallbackTitle)) ?? fallbackTitle,
                        subtitle: "Order #\(oid) • \(role.capitalized)",
                        avatar: d.string("avatar"),
                        time: "Now",
                        unread: 0,
                        isGroup: false,
                        isBroadcast: false,
                        isOnline: online,
                        peerPhone: safePhone,
                        peerRole: role,
                        bookingId: oid,
                        isPinned: false,
                        isMuted: false,
                        customTag: "",
                        peerUserId: userId > 0 ? userId : (d.dict("peer")?.int("id") ?? 0)
                    )
                }
            }
        }
        if userId > 0, let res = try? await StaffAPIClient.shared.post("v1/chat/conversations", body: ["participant_id": userId, "user_id": userId, "recipient_id": userId]) {
            let d = res.dict("data") ?? res.dict("conversation") ?? res
            let convId = d.int("id") > 0 ? d.int("id") : d.int("conversation_id")
            let uuid = d.string("uuid", fallback: convId > 0 ? "\(convId)" : "")
            let online = d.bool("is_online") || (d.dict("peer")?.bool("is_online") ?? false)
            if convId > 0 || !uuid.isEmpty {
                return StaffChatConversationItem(
                    id: convId > 0 ? "conv_\(convId)" : "uuid_\(uuid)",
                    conversationId: convId,
                    uuid: uuid,
                    title: d.string("title", fallback: fallbackTitle),
                    subtitle: role.capitalized,
                    avatar: d.string("avatar"),
                    time: "Now",
                    unread: 0,
                    isGroup: false,
                    isBroadcast: false,
                    isOnline: online,
                    peerPhone: safePhone,
                    peerRole: role,
                    bookingId: orderId ?? 0,
                    isPinned: false,
                    isMuted: false,
                    customTag: "",
                    peerUserId: userId
                )
            }
        }
        return StaffChatConversationItem(
            id: "user_\(userId)_\(orderId ?? 0)",
            conversationId: userId > 0 ? userId : (orderId ?? 0),
            uuid: "\(userId > 0 ? userId : (orderId ?? 0))",
            title: fallbackTitle,
            subtitle: role.capitalized,
            avatar: "",
            time: "Now",
            unread: 0,
            isGroup: false,
            isBroadcast: false,
            isOnline: false,
            peerPhone: safePhone,
            peerRole: role,
            bookingId: orderId ?? 0,
            isPinned: false,
            isMuted: false,
            customTag: "",
            peerUserId: userId
        )
    }

    @MainActor
    static func startJobInAppCall(orderId: Int, target: String, peerUserId: Int = 0, fallbackPhone: String = "") async -> String {
        let conv: StaffChatConversationItem
        if target == "driver" {
            conv = await resolveUserConversation(
                userId: peerUserId,
                fallbackTitle: "Assigned Driver",
                fallbackPhone: fallbackPhone,
                role: "driver",
                orderId: orderId
            )
        } else {
            conv = await resolveOrderConversation(
                orderId: orderId,
                fallbackTitle: "Order #\(orderId) Client",
                fallbackPhone: fallbackPhone
            )
        }
        await StaffVoipCallManager.shared.startOutgoingCall(
            calleeId: peerUserId > 0 ? peerUserId : conv.peerUserId,
            conversationId: conv.conversationId,
            conversationUuid: conv.uuid,
            peerName: conv.title,
            peerAvatar: conv.avatar,
            isVideo: false
        )
        return "In-App Encrypted Audio Call connecting..."
    }
}

// MARK: - Progressive Contact Sync Helper (LOCK-145: Local-First + 200-contact progressive batches)

enum StaffContactSyncService {
    static let consentPolicyVersion = "v2_two_step_affirmative"
    static let maxAutoSoftPrompts = 3

    static var isSystemAuthorized: Bool {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .authorized { return true }
        if #available(iOS 18.0, *) {
            if status == .limited { return true }
        }
        return false
    }

    static var isPermissionDeniedOrRestricted: Bool {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        return status == .denied || status == .restricted
    }

    static var hasAffirmativeConsent: Bool {
        isSystemAuthorized
            || UserDefaults.standard.string(forKey: "contacts_consent_policy_version") == consentPolicyVersion
    }

    static var isDisclosureSnoozed: Bool {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        return UserDefaults.standard.integer(forKey: "contacts_soft_disclosure_dismiss_count") >= maxAutoSoftPrompts
            || Int64(UserDefaults.standard.double(forKey: "allow_access_sheet_snoozed_until")) > nowMs
    }

    static func recordAffirmativeConsent() {
        let ud = UserDefaults.standard
        ud.set(consentPolicyVersion, forKey: "contacts_consent_policy_version")
        ud.set(Int64(Date().timeIntervalSince1970 * 1000), forKey: "contacts_consent_granted_at_ms")
    }

    static func snoozeDisclosure72h() {
        let ud = UserDefaults.standard
        let snoozeMs = Double((Date().timeIntervalSince1970 + 86400 * 3) * 1000)
        ud.set(snoozeMs, forKey: "allow_access_sheet_snoozed_until")
        let nextCount = ud.integer(forKey: "contacts_soft_disclosure_dismiss_count") + 1
        ud.set(nextCount, forKey: "contacts_soft_disclosure_dismiss_count")
    }

    static func requestAccessAfterConsent() async -> Bool {
        recordAffirmativeConsent()
        let store = CNContactStore()
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if isSystemAuthorized {
            await MainActor.run {
                StaffContactAutoObserver.shared.contactsPrivacyEnabled = true
            }
            return true
        }
        if status == .notDetermined {
            let granted = (try? await store.requestAccess(for: .contacts)) ?? false
            if granted {
                await MainActor.run {
                    StaffContactAutoObserver.shared.contactsPrivacyEnabled = true
                }
            }
            return granted
        }
        return false
    }

    static func loadLocalDeviceContactsIfPermitted() async -> [[String: Any]] {
        let store = CNContactStore()
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .notDetermined {
            guard hasAffirmativeConsent else { return [] }
            let granted = (try? await store.requestAccess(for: .contacts)) ?? false
            if !granted { return [] }
        } else if !isSystemAuthorized {
            return []
        }

        let keys: [CNKeyDescriptor] = [
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor
        ]
        let request = CNContactFetchRequest(keysToFetch: keys)
        var localItems: [[String: Any]] = []

        try? store.enumerateContacts(with: request) { contact, _ in
            let fullName = "\(contact.givenName) \(contact.familyName)".trimmingCharacters(in: .whitespacesAndNewlines)
            for num in contact.phoneNumbers {
                let phone = num.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if phone.count >= 7 {
                    localItems.append([
                        "name": fullName.isEmpty ? phone : fullName,
                        "phone": phone,
                        "is_registered": false,
                        "role": "Phone Contact"
                    ])
                }
            }
        }
        return localItems
    }

    static func syncDeviceContactsIfPermitted() async -> [[String: Any]] {
        let (privacyEnabled, deviceId) = await MainActor.run {
            (StaffContactAutoObserver.shared.contactsPrivacyEnabled, StaffContactAutoObserver.shared.deviceInstallId)
        }
        guard privacyEnabled else { return [] }
        let localContacts = await loadLocalDeviceContactsIfPermitted()
        guard !localContacts.isEmpty else { return [] }

        let rawContacts: [[String: String]] = localContacts.compactMap { item in
            let name = item.string("name")
            let phone = item.string("phone")
            guard !phone.isEmpty else { return nil }
            return ["name": name, "phone": phone]
        }

        var matchedDirectory: [[String: Any]] = []
        let batchSize = 200
        var startIndex = 0
        while startIndex < rawContacts.count {
            let endIndex = min(startIndex + batchSize, rawContacts.count)
            let chunk = Array(rawContacts[startIndex..<endIndex])
            if let res = try? await StaffAPIClient.shared.post("v1/messenger/contacts/sync", body: [
                "device_id": deviceId,
                "platform": "ios",
                "app": "staff",
                "app_type": "staff",
                "app_source": "staff_app",
                "contacts": chunk
            ]) {
                let matches = res.dictArray("matches").isEmpty ? res.dictArray("data") : res.dictArray("matches")
                matchedDirectory.append(contentsOf: matches)
            }
            startIndex = endIndex
        }
        return matchedDirectory
    }
}

// MARK: - Media Kind Detection & Interactive Voice Note Player Bubble (1x/1.5x/2x + Proximity Earpiece)

enum StaffChatMediaKindHelper {
    static func isAudio(_ url: String, type: String = "") -> Bool {
        let t = type.lowercased()
        if t == "audio" || t == "voice" || t == "voice_note" { return true }
        let clean = url.components(separatedBy: "?").first?.lowercased() ?? url.lowercased()
        return [".m4a", ".mp3", ".wav", ".aac", ".ogg", ".caf"].contains { clean.hasSuffix($0) }
    }

    static func isVideo(_ url: String, type: String = "") -> Bool {
        let t = type.lowercased()
        if t == "video" { return true }
        let clean = url.components(separatedBy: "?").first?.lowercased() ?? url.lowercased()
        return [".mp4", ".mov", ".m4v", ".m3u8"].contains { clean.hasSuffix($0) }
    }
}

private struct StaffVoiceNoteBubbleView: View {
    let urlString: String
    let isMe: Bool
    let label: String

    @State private var player: AVPlayer?
    @State private var isPlaying = false
    @State private var playbackRate: Float = 1.0
    @State private var endObserver: NSObjectProtocol?
    @State private var proximityObserver: NSObjectProtocol?

    var body: some View {
        HStack(spacing: 10) {
            Button {
                togglePlayback()
            } label: {
                Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(isMe ? .white : StaffTheme.gold)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 4) {
                Text(label.isEmpty ? "Voice Note" : label)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(isMe ? .white : StaffTheme.ink)
                    .lineLimit(1)

                HStack(spacing: 2.5) {
                    ForEach(0..<14, id: \.self) { idx in
                        let h: CGFloat = CGFloat(5 + ((idx * 5 + 3) % 12))
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(isPlaying ? StaffTheme.gold : (isMe ? Color.white.opacity(0.6) : StaffTheme.textMuted.opacity(0.6)))
                            .frame(width: 2.5, height: h)
                    }
                }
            }

            Spacer(minLength: 4)

            Button {
                cycleSpeed()
            } label: {
                Text(playbackRate == 1.5 ? "1.5x" : "\(Int(playbackRate))x")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(isMe ? StaffTheme.rose : .black)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(isMe ? Color.white : StaffTheme.gold)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: 260)
        .background(isMe ? StaffTheme.rose : StaffTheme.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .onDisappear {
            stopAndCleanup()
        }
    }

    private func cycleSpeed() {
        if playbackRate == 1.0 {
            playbackRate = 1.5
        } else if playbackRate == 1.5 {
            playbackRate = 2.0
        } else {
            playbackRate = 1.0
        }
        if isPlaying {
            player?.rate = playbackRate
        }
    }

    private func applyProximityAudioRoute() {
        let nearEar = UIDevice.current.proximityState
        let session = AVAudioSession.sharedInstance()
        if nearEar {
            try? session.setCategory(.playAndRecord, mode: .voiceChat, options: [])
            try? session.overrideOutputAudioPort(.none)
        } else {
            try? session.setCategory(.playback, mode: .default, options: [])
        }
        try? session.setActive(true)
    }

    private func togglePlayback() {
        guard let url = URL(string: urlString) else { return }
        if isPlaying {
            player?.pause()
            isPlaying = false
            UIDevice.current.isProximityMonitoringEnabled = false
            return
        }
        UIDevice.current.isProximityMonitoringEnabled = true
        applyProximityAudioRoute()
        if proximityObserver == nil {
            proximityObserver = NotificationCenter.default.addObserver(
                forName: UIDevice.proximityStateDidChangeNotification,
                object: nil,
                queue: .main
            ) { _ in
                applyProximityAudioRoute()
            }
        }
        if let existing = player {
            existing.playImmediately(atRate: playbackRate)
            isPlaying = true
            return
        }
        let item = AVPlayerItem(url: url)
        let av = AVPlayer(playerItem: item)
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { _ in
            av.seek(to: .zero)
            isPlaying = false
            UIDevice.current.isProximityMonitoringEnabled = false
        }
        player = av
        av.playImmediately(atRate: playbackRate)
        isPlaying = true
    }

    private func stopAndCleanup() {
        player?.pause()
        isPlaying = false
        UIDevice.current.isProximityMonitoringEnabled = false
        if let obs = endObserver {
            NotificationCenter.default.removeObserver(obs)
            endObserver = nil
        }
        if let pObs = proximityObserver {
            NotificationCenter.default.removeObserver(pObs)
            proximityObserver = nil
        }
    }
}

// MARK: - Main Staff Chat Inbox View

struct StaffChatView: View {
    @Environment(StaffAuthStore.self) private var auth
    @StateObject private var soketi = StaffSoketiRealtimeClient.shared
    @State private var conversations: [StaffChatConversationItem] = []
    @State private var stories: [[String: Any]] = []
    @State private var platformSpecialists: [[String: Any]] = []
    @State private var searchText = ""
    @State private var searchMode = "Local"
    @State private var selectedFilter = "All"
    @State private var isLoading = true

    @State private var showNewChatSheet = false
    @State private var showNewGroupSheet = false
    @State private var showNewBroadcastSheet = false
    @State private var showCallHistorySheet = false
    @State private var showStarredMessagesSheet = false
    @State private var showStorySheet = false
    @State private var showContactsDisclosureSheet = false
    @State private var showContactsPrivacySheet = false
    @State private var showContactsSettingsAlert = false
    @State private var hasCheckedAutoContactsDisclosure = false
    @State private var selectedStatusStory: [String: Any]?
    @State private var showStatusViewerSheet = false
    @State private var lightboxItem: StaffLightboxItem?
    @State private var showRenameAlert = false
    @State private var renamingConversation: StaffChatConversationItem?
    @State private var renameText = ""
    @State private var activeConversation: StaffChatConversationItem?
    @State private var clearOrDeleteConversation: StaffChatConversationItem?
    @State private var archivedConvIds: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "archived_conv_ids") ?? [])
    @State private var viewedStoryIds: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "viewed_story_ids") ?? [])
    @State private var blockedConvIds: Set<String> = StaffModerationStore.blockedConvIds()
    @State private var blockedUserIds: Set<Int> = StaffModerationStore.blockedUserIds()
    @State private var vaultedConvIds: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "staff_chat_vault_conv_ids") ?? [])
    @State private var isVaultUnlocked = false
    @State private var showVaultPinSheet = false
    @State private var vaultPinSetupMode = false
    @State private var pendingVaultConversation: StaffChatConversationItem?
    @State private var inboxModerationToast: String?

    private let filters = ["All", "Unread", "Pinned", "Bookings", "Direct", "Drivers", "Groups", "Broadcasts", "Archived", "🔒 Vault", "🚫 Blocked"]

    // Strict 1-row-per-peer deduplication: deduplicate by uid:\(peerUserId) FIRST when peerUserId > 0 && !isGroup && !isBroadcast
    private var cleanConversations: [StaffChatConversationItem] {
        let myId = auth.user?.id ?? 0
        let myName = auth.user?.name ?? ""
        let myPhone = auth.user?.phone ?? ""
        var result: [StaffChatConversationItem] = []
        var keyToIndex: [String: Int] = [:]
        let sorted = conversations.filter { $0.isAllowedForStaffViewer(myUserId: myId, myName: myName, myPhone: myPhone) }.sorted { a, b in
            if a.isPinned != b.isPinned { return a.isPinned && !b.isPinned }
            return false
        }
        for c in sorted {
            let key: String
            if c.isGroup || c.isBroadcast {
                key = c.conversationId > 0 ? "grp_\(c.conversationId)" : "grp_\(c.uuid)"
            } else if c.peerUserId > 0 {
                key = "uid:\(c.peerUserId)"
            } else {
                let digits = c.peerPhone.filter { $0.isNumber }
                let phoneTail = digits.count >= 9 ? String(digits.suffix(9)) : ""
                let normTitle = c.title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                if !phoneTail.isEmpty {
                    key = "phone_\(phoneTail)"
                } else if normTitle.contains("sheraz aslam") || normTitle.contains("sherazaslam") {
                    key = "support:sheraz_aslam"
                } else if normTitle.contains("lipslay official") || normTitle.contains("lipslay customer care") || normTitle.contains("lipslay support") || normTitle.contains("lipslay dispatch") {
                    key = "support:lipslay_agency"
                } else if !normTitle.isEmpty {
                    key = "title_\(normTitle)"
                } else {
                    key = c.conversationId > 0 ? "id_\(c.conversationId)" : "u_\(c.uuid)"
                }
            }
            if let existingIdx = keyToIndex[key] {
                result[existingIdx].unread += c.unread
                if c.isPinned { result[existingIdx].isPinned = true }
            } else {
                keyToIndex[key] = result.count
                result.append(c)
            }
        }
        return result
    }

    private func isArchived(_ c: StaffChatConversationItem) -> Bool {
        archivedConvIds.contains(c.id) || archivedConvIds.contains(c.uuid) || archivedConvIds.contains("\(c.conversationId)")
    }

    private func toggleArchive(_ c: StaffChatConversationItem) {
        let nowArchived: Bool
        if isArchived(c) {
            archivedConvIds.remove(c.id)
            archivedConvIds.remove(c.uuid)
            archivedConvIds.remove("\(c.conversationId)")
            nowArchived = false
        } else {
            archivedConvIds.insert(c.id)
            nowArchived = true
        }
        UserDefaults.standard.set(Array(archivedConvIds), forKey: "archived_conv_ids")
        syncUnreadBadge()
        Task {
            let uuidOrId = !c.uuid.isEmpty ? c.uuid : "\(c.conversationId)"
            _ = try? await StaffAPIClient.shared.post("messenger/conversations/\(uuidOrId)/clear-archive", body: [
                "action": nowArchived ? "archive" : "unarchive",
                "archived": nowArchived
            ])
        }
    }

    private func clearChat(_ c: StaffChatConversationItem) {
        if let idx = conversations.firstIndex(where: { $0.id == c.id }) {
            conversations[idx].subtitle = "Chat cleared"
            conversations[idx].unread = 0
        }
        syncUnreadBadge()
        Task {
            let uuidOrId = !c.uuid.isEmpty ? c.uuid : "\(c.conversationId)"
            _ = try? await StaffAPIClient.shared.post("messenger/conversations/\(uuidOrId)/clear-archive", body: [
                "action": "clear"
            ])
        }
    }

    private func deleteChat(_ c: StaffChatConversationItem) {
        conversations.removeAll { $0.id == c.id }
        syncUnreadBadge()
        Task {
            let idStr = c.conversationId > 0 ? "\(c.conversationId)" : c.uuid
            if (try? await StaffAPIClient.shared.delete("messenger/conversations/\(idStr)")) == nil {
                _ = try? await StaffAPIClient.shared.delete("v1/chat/conversations/\(idStr)")
            }
        }
    }

    private func syncUnreadBadge() {
        let total = cleanConversations
            .filter { !isBlocked($0) && !isArchived($0) && !isVaulted($0) }
            .reduce(0) { $0 + $1.unread }
        StaffUnreadBadgeStore.shared.chatUnreadCount = total
    }

    private func isVaulted(_ c: StaffChatConversationItem) -> Bool {
        vaultedConvIds.contains(c.id)
            || (!c.uuid.isEmpty && vaultedConvIds.contains(c.uuid))
            || (c.conversationId > 0 && vaultedConvIds.contains("\(c.conversationId)"))
    }

    private func moveOrRemoveFromVault(_ c: StaffChatConversationItem) {
        if isVaulted(c) {
            vaultedConvIds.remove(c.id)
            if !c.uuid.isEmpty { vaultedConvIds.remove(c.uuid) }
            if c.conversationId > 0 { vaultedConvIds.remove("\(c.conversationId)") }
            UserDefaults.standard.set(Array(vaultedConvIds), forKey: "staff_chat_vault_conv_ids")
            syncUnreadBadge()
            showInboxToast("Removed \(c.title) from Chat Vault.")
            return
        }

        if !StaffChatVaultPinStore.hasPin {
            pendingVaultConversation = c
            vaultPinSetupMode = true
            showVaultPinSheet = true
            return
        }
        commitMoveToVault(c)
    }

    private func commitMoveToVault(_ c: StaffChatConversationItem) {
        vaultedConvIds.insert(c.id)
        if !c.uuid.isEmpty { vaultedConvIds.insert(c.uuid) }
        if c.conversationId > 0 { vaultedConvIds.insert("\(c.conversationId)") }
        UserDefaults.standard.set(Array(vaultedConvIds), forKey: "staff_chat_vault_conv_ids")
        syncUnreadBadge()
        showInboxToast("Moved \(c.title) to Chat Vault.")
    }

    private func isBlocked(_ c: StaffChatConversationItem) -> Bool {
        c.customTag.lowercased().contains("blocked") ||
        blockedConvIds.contains(c.id) ||
        blockedConvIds.contains(c.uuid) ||
        (c.conversationId > 0 && blockedConvIds.contains("\(c.conversationId)")) ||
        (c.peerUserId > 0 && blockedUserIds.contains(c.peerUserId))
    }

    private func storyUserId(_ st: [String: Any]) -> Int {
        st.int("user_id") > 0 ? st.int("user_id") : (st.dict("user")?.int("id") ?? 0)
    }

    private func storyUniqueKey(_ st: [String: Any]) -> String {
        let idVal = st.int("id")
        if idVal > 0 { return "story_\(idVal)" }
        let u = st.string("uuid")
        if !u.isEmpty { return "story_\(u)" }
        return "story_u_\(storyUserId(st))_\(st.string("created_at"))"
    }

    private func isStoryWithin24Hours(_ st: [String: Any]) -> Bool {
        let raw = st.string("created_at")
        guard !raw.isEmpty else { return true }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var d = iso.date(from: raw)
        if d == nil {
            d = ISO8601DateFormatter().date(from: raw)
        }
        if d == nil {
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = "yyyy-MM-dd HH:mm:ss"
            d = df.date(from: String(raw.prefix(19)).replacingOccurrences(of: "T", with: " "))
        }
        guard let created = d else { return true }
        return Date().timeIntervalSince(created) <= 86_400
    }

    private var visibleStories: [[String: Any]] {
        stories.filter { st in
            let uid = storyUserId(st)
            guard uid <= 0 || !blockedUserIds.contains(uid) else { return false }
            return isStoryWithin24Hours(st)
        }
    }

    private func filterCount(_ filter: String) -> Int {
        switch filter {
        case "All": return cleanConversations.filter { !isBlocked($0) && !isArchived($0) && !isVaulted($0) }.count
        case "Unread": return cleanConversations.filter { !isBlocked($0) && !isArchived($0) && !isVaulted($0) && $0.unread > 0 }.count
        case "Bookings": return cleanConversations.filter { !isBlocked($0) && !isArchived($0) && !isVaulted($0) && ($0.bookingId > 0 || $0.peerRole == "booking") }.count
        case "Direct": return cleanConversations.filter { !isBlocked($0) && !isArchived($0) && !isVaulted($0) && $0.isDirect }.count
        case "Drivers": return cleanConversations.filter { !isBlocked($0) && !isArchived($0) && !isVaulted($0) && ($0.peerRole.contains("driver") || $0.title.localizedCaseInsensitiveContains("driver")) }.count
        case "Groups": return cleanConversations.filter { !isBlocked($0) && !isArchived($0) && !isVaulted($0) && $0.isGroup }.count
        case "Broadcasts": return cleanConversations.filter { !isBlocked($0) && !isArchived($0) && !isVaulted($0) && $0.isBroadcast }.count
        case "Pinned": return cleanConversations.filter { !isBlocked($0) && !isArchived($0) && !isVaulted($0) && $0.isPinned }.count
        case "Archived": return cleanConversations.filter { !isBlocked($0) && !isVaulted($0) && isArchived($0) }.count
        case "🔒 Vault": return cleanConversations.filter { !isBlocked($0) && isVaulted($0) }.count
        case "🚫 Blocked": return cleanConversations.filter { isBlocked($0) }.count
        default: return 0
        }
    }

    private var filteredConversations: [StaffChatConversationItem] {
        cleanConversations.filter { c in
            let matchesSearch = searchText.isEmpty ||
                c.title.localizedCaseInsensitiveContains(searchText) ||
                c.subtitle.localizedCaseInsensitiveContains(searchText) ||
                c.customTag.localizedCaseInsensitiveContains(searchText)
            if !matchesSearch { return false }
            let blocked = isBlocked(c)
            if selectedFilter == "🚫 Blocked" { return blocked }
            if blocked { return false }
            let vaulted = isVaulted(c)
            if selectedFilter == "🔒 Vault" {
                return isVaultUnlocked && vaulted
            }
            if vaulted { return false }
            let archived = isArchived(c)
            if selectedFilter == "Archived" { return archived }
            if archived { return false }
            switch selectedFilter {
            case "Unread":
                return c.unread > 0
            case "Bookings":
                return c.bookingId > 0 || c.peerRole == "booking"
            case "Direct":
                return c.isDirect
            case "Drivers":
                return c.peerRole.contains("driver") || c.title.localizedCaseInsensitiveContains("driver")
            case "Groups":
                return c.isGroup
            case "Broadcasts":
                return c.isBroadcast
            case "Pinned":
                return c.isPinned
            default:
                return true
            }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("Chats")
                                .font(.title2.weight(.heavy))
                                .foregroundStyle(StaffTheme.ink)
                            if soketi.isConnected {
                                Circle()
                                    .fill(StaffTheme.emerald)
                                    .frame(width: 7, height: 7)
                            }
                        }
                        let totalUnread = cleanConversations
                            .filter { !isBlocked($0) && !isArchived($0) && !isVaulted($0) }
                            .reduce(0) { $0 + $1.unread }
                        Text(totalUnread > 0 ? "\(totalUnread) unread messages" : "Clients, Drivers & Salon Team")
                            .font(.caption)
                            .foregroundStyle(totalUnread > 0 ? StaffTheme.gold : StaffTheme.textMuted)
                    }
                    Spacer()

                    Button {
                        showCallHistorySheet = true
                    } label: {
                        Image(systemName: "phone.badge.clock")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                            .frame(width: 36, height: 36)
                            .background(StaffTheme.surfaceElevated)
                            .clipShape(Circle())
                    }

                    Button {
                        showNewChatSheet = true
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(StaffTheme.rose)
                            .clipShape(Circle())
                    }

                    Menu {
                        Button {
                            showNewGroupSheet = true
                        } label: {
                            Label("New Group", systemImage: "person.3.fill")
                        }
                        Button {
                            showNewBroadcastSheet = true
                        } label: {
                            Label("New Broadcast", systemImage: "megaphone.fill")
                        }
                        Button {
                            showStarredMessagesSheet = true
                        } label: {
                            Label("Starred Messages", systemImage: "star.fill")
                        }
                        Button {
                            showNewChatSheet = true
                        } label: {
                            Label("Contacts", systemImage: "person.crop.circle.badge.plus")
                        }
                        Button {
                            showContactsPrivacySheet = true
                        } label: {
                            Label("Contacts & Privacy", systemImage: "hand.raised.fill")
                        }
                        Button {
                            showCallHistorySheet = true
                        } label: {
                            Label("Call Logs", systemImage: "phone.arrow.up.right")
                        }
                        Button {
                            selectedFilter = (selectedFilter == "Pinned") ? "All" : "Pinned"
                        } label: {
                            Label("Pinned Chats", systemImage: "pin.fill")
                        }
                        Button {
                            Task { await markAllConversationsRead() }
                        } label: {
                            Label("Mark all as read", systemImage: "checkmark.circle.fill")
                        }
                        Divider()
                        Button {
                            showContactsPrivacySheet = true
                        } label: {
                            Label("Chat & Privacy Settings", systemImage: "lock.shield")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .rotationEffect(.degrees(90))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                            .frame(width: 36, height: 36)
                            .background(StaffTheme.surfaceElevated)
                            .clipShape(Circle())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 8)

                if let toast = inboxModerationToast {
                    Text(toast)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(StaffTheme.gold)
                        .clipShape(Capsule())
                        .padding(.bottom, 6)
                }

                // Stories / 24h Status Carousel (<24h filtered, #94A3B8 ring for viewed stories)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        Button {
                            showStorySheet = true
                        } label: {
                            VStack(spacing: 4) {
                                ZStack(alignment: .bottomTrailing) {
                                    StaffAvatarView(url: auth.user?.avatar, name: auth.user?.name ?? "Me", size: 48)
                                        .overlay(Circle().stroke(StaffTheme.rose, lineWidth: 2))
                                    Image(systemName: "plus.circle.fill")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(StaffTheme.rose)
                                        .background(Circle().fill(StaffTheme.background))
                                }
                                Text("My Status")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(StaffTheme.ink)
                            }
                        }
                        .buttonStyle(.plain)

                        ForEach(Array(visibleStories.enumerated()), id: \.offset) { _, st in
                            let sKey = storyUniqueKey(st)
                            let isViewed = viewedStoryIds.contains(sKey)
                            Button {
                                viewedStoryIds.insert(sKey)
                                UserDefaults.standard.set(Array(viewedStoryIds), forKey: "viewed_story_ids")
                                selectedStatusStory = st
                                showStatusViewerSheet = true
                            } label: {
                                VStack(spacing: 4) {
                                    StaffAvatarView(
                                        url: st.string("user_avatar", fallback: st.string("avatar")),
                                        name: st.string("user_name", fallback: "Pro"),
                                        size: 48
                                    )
                                    .overlay(
                                        Circle().stroke(
                                            isViewed ? Color(hex: 0x94A3B8) : StaffTheme.gold,
                                            lineWidth: 2
                                        )
                                    )
                                    Text(st.string("user_name", fallback: "Pro").components(separatedBy: " ").first ?? "Pro")
                                        .font(.system(size: 10))
                                        .foregroundStyle(isViewed ? Color(hex: 0x94A3B8) : StaffTheme.textMuted)
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }

                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(StaffTheme.textMuted)
                        TextField(
                            searchMode == "Local" ? "Search chats, orders, tags..." : "Search Platform Specialists...",
                            text: $searchText
                        )
                        .font(.subheadline)
                        .foregroundStyle(StaffTheme.ink)
                        .onChange(of: searchText) { _, q in
                            if searchMode == "Specialists" && q.count >= 2 {
                                Task { await searchPlatformSpecialists(query: q) }
                            }
                        }
                        if !searchText.isEmpty {
                            Button { searchText = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(StaffTheme.textMuted)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(StaffTheme.surface)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(StaffTheme.border, lineWidth: 1))

                    Button {
                        searchMode = (searchMode == "Local") ? "Specialists" : "Local"
                        if searchMode == "Specialists" && !searchText.isEmpty {
                            Task { await searchPlatformSpecialists(query: searchText) }
                        }
                    } label: {
                        Text(searchMode == "Local" ? "All Pros" : "Inbox")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(searchMode == "Specialists" ? .black : StaffTheme.gold)
                            .padding(.horizontal, 10)
                            .frame(height: 40)
                            .background(searchMode == "Specialists" ? StaffTheme.gold : StaffTheme.surface)
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(StaffTheme.gold.opacity(0.5), lineWidth: 1))
                    }
                }
                .padding(.horizontal, 16)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(filters, id: \.self) { f in
                            let selected = selectedFilter == f
                            let count = filterCount(f)
                            Button {
                                selectedFilter = f
                                if f == "🔒 Vault" && !isVaultUnlocked {
                                    vaultPinSetupMode = !StaffChatVaultPinStore.hasPin
                                    showVaultPinSheet = true
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(f)
                                        .font(.caption.weight(.bold))
                                    if count > 0 {
                                        Text("\(count)")
                                            .font(.system(size: 10, weight: .heavy))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(selected ? Color.white.opacity(0.22) : StaffTheme.surfaceElevated)
                                            .clipShape(Capsule())
                                    }
                                }
                                .foregroundStyle(selected ? .white : StaffTheme.textMuted)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(selected ? StaffTheme.rose : StaffTheme.surface)
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(selected ? StaffTheme.rose : StaffTheme.border, lineWidth: 1))
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }

                if searchMode == "Specialists" && !searchText.isEmpty {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(platformSpecialists.enumerated()), id: \.offset) { _, sp in
                                let uid = sp.int("id") > 0 ? sp.int("id") : sp.int("user_id")
                                let name = sp.string("name", fallback: "Specialist")
                                let role = sp.string("designation", fallback: sp.string("role", fallback: "Beauty Specialist"))
                                let avatar = sp.string("avatar", fallback: sp.string("image"))
                                Button {
                                    Task {
                                        let conv = await StaffChatResolution.resolveUserConversation(
                                            userId: uid,
                                            fallbackTitle: name,
                                            fallbackPhone: sp.string("phone"),
                                            role: role
                                        )
                                        activeConversation = conv
                                    }
                                } label: {
                                    HStack(spacing: 12) {
                                        StaffAvatarView(url: avatar, name: name, size: 50)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(name)
                                                .font(.system(size: 15.5, weight: .semibold))
                                                .foregroundStyle(StaffTheme.ink)
                                            Text(role)
                                                .font(.caption)
                                                .foregroundStyle(StaffTheme.gold)
                                        }
                                        Spacer()
                                        Text("Chat")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(StaffTheme.rose)
                                            .clipShape(Capsule())
                                    }
                                    .padding(.horizontal, 16)
                                    .frame(height: 68)
                                }
                                .buttonStyle(.plain)
                                Divider().background(StaffTheme.border.opacity(0.45)).padding(.leading, 78)
                            }
                        }
                    }
                } else if selectedFilter == "🔒 Vault" && !isVaultUnlocked {
                    Spacer()
                    VStack(spacing: 14) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 46))
                            .foregroundStyle(StaffTheme.gold)
                        Text("Chat Vault Locked")
                            .font(.headline.weight(.heavy))
                            .foregroundStyle(StaffTheme.ink)
                        Text("Vaulted conversations stay hidden from your inbox until unlocked with your 4-digit PIN or Face ID.")
                            .font(.caption)
                            .foregroundStyle(StaffTheme.textMuted)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 38)
                        Button {
                            vaultPinSetupMode = !StaffChatVaultPinStore.hasPin
                            showVaultPinSheet = true
                        } label: {
                            Label("Unlock Chat Vault", systemImage: "faceid")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 22)
                                .padding(.vertical, 12)
                                .background(StaffTheme.gold)
                                .clipShape(Capsule())
                        }
                    }
                    Spacer()
                } else if isLoading && cleanConversations.isEmpty {
                    Spacer()
                    ProgressView().tint(StaffTheme.rose)
                    Spacer()
                } else if filteredConversations.isEmpty {
                    Spacer()
                    VStack(spacing: 14) {
                        Image(systemName: "bubble.left.and.bubble.right.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(StaffTheme.textMuted.opacity(0.5))
                        Text("No conversations in \(selectedFilter)")
                            .font(.headline)
                            .foregroundStyle(StaffTheme.ink)
                        Text("Start a chat with any customer, driver, or salon team member.")
                            .font(.caption)
                            .foregroundStyle(StaffTheme.textMuted)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 40)
                        Button {
                            showNewChatSheet = true
                        } label: {
                            Label("Start New Chat", systemImage: "plus.bubble.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 11)
                                .background(StaffTheme.rose)
                                .clipShape(Capsule())
                        }
                    }
                    Spacer()
                } else {
                    if selectedFilter == "🔒 Vault" && isVaultUnlocked {
                        HStack(spacing: 10) {
                            Image(systemName: "lock.open.fill")
                                .foregroundStyle(StaffTheme.gold)
                            Text("Vault Unlocked")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(StaffTheme.ink)
                            Spacer()
                            Button("Change PIN") {
                                vaultPinSetupMode = true
                                showVaultPinSheet = true
                            }
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(StaffTheme.gold)
                            Button("Lock") {
                                withAnimation {
                                    isVaultUnlocked = false
                                    selectedFilter = "All"
                                }
                            }
                            .font(.caption2.weight(.heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(StaffTheme.rose)
                            .clipShape(Capsule())
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(StaffTheme.surfaceElevated)
                    }
                    List {
                        ForEach(filteredConversations) { conv in
                            Button {
                                activeConversation = conv
                            } label: {
                                whatsappFlatConversationRow(conv)
                            }
                            .buttonStyle(.plain)
                            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                            .listRowBackground(StaffTheme.background)
                            .listRowSeparatorTint(StaffTheme.border.opacity(0.45))
                            .alignmentGuide(.listRowSeparatorLeading) { _ in 62 }
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button {
                                    togglePin(conv)
                                } label: {
                                    Label(conv.isPinned ? "Unpin" : "Pin", systemImage: conv.isPinned ? "pin.slash.fill" : "pin.fill")
                                }
                                .tint(StaffTheme.gold)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    clearOrDeleteConversation = conv
                                } label: {
                                    Label("Clear / Delete", systemImage: "trash.fill")
                                }
                                Button {
                                    toggleArchive(conv)
                                } label: {
                                    Label(isArchived(conv) ? "Unarchive" : "Archive", systemImage: "archivebox.fill")
                                }
                                .tint(.indigo)
                                Button {
                                    moveOrRemoveFromVault(conv)
                                } label: {
                                    Label(isVaulted(conv) ? "Remove from Vault" : "Move to Vault", systemImage: isVaulted(conv) ? "lock.open.fill" : "lock.fill")
                                }
                                .tint(StaffTheme.gold)
                                Button {
                                    toggleMute(conv)
                                } label: {
                                    Label(conv.isMuted ? "Unmute" : "Mute", systemImage: conv.isMuted ? "bell.fill" : "bell.slash.fill")
                                }
                                .tint(.purple)
                            }
                            .contextMenu {
                                Button {
                                    togglePin(conv)
                                } label: {
                                    Label(conv.isPinned ? "Unpin Chat" : "Pin to Top", systemImage: "pin")
                                }
                                Button {
                                    moveOrRemoveFromVault(conv)
                                } label: {
                                    Label(isVaulted(conv) ? "Remove from Vault" : "Move to Vault", systemImage: isVaulted(conv) ? "lock.open.fill" : "lock.fill")
                                }
                                Button {
                                    toggleArchive(conv)
                                } label: {
                                    Label(isArchived(conv) ? "📤 Unarchive Chat" : "📥 Archive Chat", systemImage: "archivebox")
                                }
                                Button {
                                    renamingConversation = conv
                                    renameText = conv.title
                                    showRenameAlert = true
                                } label: {
                                    Label("Rename Contact / Alias", systemImage: "pencil")
                                }
                                Menu("Set Custom Tag") {
                                    ForEach(["VIP Client", "Bridal", "Urgent", "Follow Up", "Blocked", "Clear Tag"], id: \.self) { tag in
                                        Button(tag) {
                                            setCustomTag(conv, tag: tag == "Clear Tag" ? "" : tag)
                                        }
                                    }
                                }
                                Button {
                                    toggleMute(conv)
                                } label: {
                                    Label(conv.isMuted ? "Unmute Notifications" : "Mute Notifications", systemImage: "bell.slash")
                                }
                                Divider()
                                Menu("Report Contact") {
                                    ForEach(["Spam", "Inappropriate Content", "Harassment or Abuse"], id: \.self) { reason in
                                        Button(reason) {
                                            reportConversationPeer(conv, reason: reason)
                                        }
                                    }
                                }
                                Button(role: isBlocked(conv) ? nil : .destructive) {
                                    toggleBlockConversation(conv)
                                } label: {
                                    Label(isBlocked(conv) ? "Unblock Contact" : "Block Contact", systemImage: "hand.raised.fill")
                                }
                                Divider()
                                Button {
                                    clearOrDeleteConversation = conv
                                } label: {
                                    Label("Clear or Delete Chat...", systemImage: "trash.slash")
                                }
                                Button {
                                    clearChat(conv)
                                } label: {
                                    Label("Clear Chat", systemImage: "eraser")
                                }
                                Button(role: .destructive) {
                                    deleteChat(conv)
                                } label: {
                                    Label("Delete Chat", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .refreshable {
                        await loadInbox(silent: false)
                    }
                }
            }
            .background(StaffTheme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .onReceive(NotificationCenter.default.publisher(for: .staffModerationDidChange)) { _ in
                blockedConvIds = StaffModerationStore.blockedConvIds()
                blockedUserIds = StaffModerationStore.blockedUserIds()
            }
            .onReceive(NotificationCenter.default.publisher(for: .staffSoketiChatEventReceived)) { _ in
                if StaffApiClient.isAppInForeground {
                    Task { await loadInbox(silent: true) }
                }
            }
            .navigationDestination(item: $activeConversation) { conv in
                StaffChatThreadView(conversation: conv)
            }
            .confirmationDialog(
                "Clear or Delete Chat?",
                isPresented: Binding(
                    get: { clearOrDeleteConversation != nil },
                    set: { if !$0 { clearOrDeleteConversation = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let target = clearOrDeleteConversation {
                    Button("Clear Messages Only (Keep Chat)") {
                        clearChat(target)
                        clearOrDeleteConversation = nil
                    }
                    Button("Delete Entire Chat", role: .destructive) {
                        deleteChat(target)
                        clearOrDeleteConversation = nil
                    }
                    Button("Cancel", role: .cancel) {
                        clearOrDeleteConversation = nil
                    }
                }
            }
            .sheet(isPresented: $showNewChatSheet) {
                StaffNewChatContactSheet { selectedConv in
                    showNewChatSheet = false
                    pushConversationAfterSheetDismiss(selectedConv)
                }
            }
            .sheet(isPresented: $showNewGroupSheet) {
                StaffNewGroupSheet(isBroadcast: false) { createdConv in
                    showNewGroupSheet = false
                    Task { await loadInbox(silent: true) }
                    pushConversationAfterSheetDismiss(createdConv)
                }
            }
            .sheet(isPresented: $showNewBroadcastSheet) {
                StaffNewGroupSheet(isBroadcast: true) { createdConv in
                    showNewBroadcastSheet = false
                    Task { await loadInbox(silent: true) }
                    pushConversationAfterSheetDismiss(createdConv)
                }
            }
            .sheet(isPresented: $showCallHistorySheet) {
                StaffCallHistorySheet()
                    .environment(StaffAuthStore.shared)
            }
            .sheet(isPresented: $showStarredMessagesSheet) {
                StaffStarredMessagesSheet()
            }
            .sheet(isPresented: $showStorySheet) {
                StaffPostStatusSheet {
                    Task { await loadInbox(silent: true) }
                }
            }
            .sheet(isPresented: $showStatusViewerSheet) {
                if let st = selectedStatusStory {
                    StaffStatusViewerSheet(story: st)
                }
            }
            .sheet(item: $lightboxItem) { item in
                StaffMediaLightboxSheet(url: item.url, title: item.title)
            }
            .sheet(isPresented: $showContactsDisclosureSheet) {
                StaffContactsDisclosureSheet(
                    onAllow: {
                        showContactsDisclosureSheet = false
                        Task {
                            let granted = await StaffContactSyncService.requestAccessAfterConsent()
                            if granted {
                                _ = await StaffContactSyncService.syncDeviceContactsIfPermitted()
                                await loadInbox(silent: false)
                            } else if StaffContactSyncService.isPermissionDeniedOrRestricted {
                                showContactsSettingsAlert = true
                            }
                        }
                    },
                    onSkip: {
                        StaffContactSyncService.snoozeDisclosure72h()
                        showContactsDisclosureSheet = false
                    }
                )
            }
            .sheet(isPresented: $showContactsPrivacySheet) {
                StaffContactsPrivacySettingsSheet()
            }
            .sheet(isPresented: $showVaultPinSheet) {
                StaffChatVaultPinSheet(
                    isSetupMode: vaultPinSetupMode,
                    onUnlockedOrSet: {
                        isVaultUnlocked = true
                        if let pending = pendingVaultConversation {
                            pendingVaultConversation = nil
                            commitMoveToVault(pending)
                        }
                    }
                )
            }
            .alert("Contacts Access Required", isPresented: $showContactsSettingsAlert) {
                Button("Open iOS Settings") {
                    StaffContactAutoObserver.openAppSettings()
                }
                Button("Not Now", role: .cancel) {}
            } message: {
                Text("Contacts permission is turned off in iOS Settings. Open iOS Settings to enable Contacts access for Lipslay Staff.")
            }
            .alert("Rename Chat Contact", isPresented: $showRenameAlert) {
                TextField("Contact Name", text: $renameText)
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    if let target = renamingConversation {
                        saveCustomAlias(target, alias: renameText)
                    }
                }
            }
            .task {
                if !hasCheckedAutoContactsDisclosure {
                    hasCheckedAutoContactsDisclosure = true
                    if StaffSessionStore.shared.isLoggedIn,
                       CNContactStore.authorizationStatus(for: .contacts) == .notDetermined,
                       !StaffContactSyncService.hasAffirmativeConsent,
                       !StaffContactSyncService.isDisclosureSnoozed
                    {
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                        if !Task.isCancelled,
                           StaffSessionStore.shared.isLoggedIn,
                           CNContactStore.authorizationStatus(for: .contacts) == .notDetermined,
                           !StaffContactSyncService.hasAffirmativeConsent,
                           !StaffContactSyncService.isDisclosureSnoozed
                        {
                            showContactsDisclosureSheet = true
                        }
                    }
                }
            }
            .task {
                await soketi.connectIfNeeded()
                await loadInbox(silent: false)
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: soketi.isConnected ? 8_000_000_000 : 3_500_000_000)
                    if Task.isCancelled { break }
                    guard StaffApiClient.isAppInForeground && StaffSessionStore.shared.isLoggedIn else { continue }
                    await StaffScheduledOutboxStore.dispatchDueMessages()
                    await soketi.connectIfNeeded()
                    await loadInbox(silent: true)
                }
            }
        }
    }

    private func pushConversationAfterSheetDismiss(_ conv: StaffChatConversationItem) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 320_000_000)
            activeConversation = conv
        }
    }

    private func showInboxToast(_ text: String) {
        inboxModerationToast = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            if inboxModerationToast == text {
                inboxModerationToast = nil
            }
        }
    }

    private func reportConversationPeer(_ conv: StaffChatConversationItem, reason: String) {
        showInboxToast("Reported \(conv.title) (\(reason)).")
        Task {
            await StaffModerationStore.reportContent(
                targetType: "chat_conversation",
                targetId: !conv.uuid.isEmpty ? conv.uuid : "\(conv.conversationId)",
                reportedUserId: conv.peerUserId,
                reason: reason
            )
        }
    }

    private func toggleBlockConversation(_ conv: StaffChatConversationItem) {
        let newBlocked = !isBlocked(conv)
        if !newBlocked {
            UserDefaults.standard.set("", forKey: "staff_chat_tag_\(conv.id)")
            if let idx = conversations.firstIndex(where: { $0.id == conv.id }) {
                conversations[idx].customTag = ""
            }
        }
        StaffModerationStore.setBlocked(
            blocked: newBlocked,
            userId: conv.peerUserId,
            convKey: conv.id,
            uuid: conv.uuid,
            convId: conv.conversationId
        )
        blockedConvIds = StaffModerationStore.blockedConvIds()
        blockedUserIds = StaffModerationStore.blockedUserIds()
        showInboxToast(newBlocked ? "\(conv.title) blocked." : "\(conv.title) unblocked.")
        if conv.peerUserId > 0 {
            Task {
                await StaffModerationStore.syncBlockServer(userId: conv.peerUserId, blocked: newBlocked, reason: "inbox_block_toggle")
            }
        }
    }

    private func whatsappFlatConversationRow(_ conv: StaffChatConversationItem) -> some View {
        let draftKey = "draft_\(!conv.uuid.isEmpty ? conv.uuid : "\(conv.conversationId)")"
        let savedDraft = (UserDefaults.standard.string(forKey: draftKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let myId = auth.user?.id ?? 0
        let isOutgoingLast = (myId > 0 && conv.lastMessageSenderId == myId) || conv.subtitle.lowercased().hasPrefix("you:")

        return HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                StaffAvatarView(url: conv.avatar, name: conv.title, size: 50)
                    .onTapGesture {
                        if !conv.avatar.isEmpty {
                            lightboxItem = StaffLightboxItem(url: conv.avatar, title: conv.title)
                        }
                    }
                if conv.isOnline {
                    Circle()
                        .fill(Color(hex: 0x10B981))
                        .frame(width: 11, height: 11)
                        .overlay(Circle().stroke(StaffTheme.background, lineWidth: 2))
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(conv.title)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(StaffTheme.ink)
                        .lineLimit(1)

                    roleBadgeChip(for: conv)

                    if !conv.customTag.isEmpty {
                        Text(conv.customTag)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(StaffTheme.gold)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(StaffTheme.gold.opacity(0.15))
                            .clipShape(Capsule())
                    }

                    Spacer(minLength: 4)

                    if conv.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(StaffTheme.gold)
                    }
                    if conv.isMuted {
                        Image(systemName: "bell.slash.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(StaffTheme.textMuted)
                    }

                    Text(conv.time)
                        .font(.system(size: 11, weight: conv.unread > 0 ? .bold : .regular))
                        .foregroundStyle(conv.unread > 0 ? Color(hex: 0x10B981) : StaffTheme.textMuted)
                }

                HStack(spacing: 5) {
                    if !savedDraft.isEmpty {
                        Text("Draft: \(savedDraft)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color(hex: 0x10B981))
                            .lineLimit(1)
                    } else {
                        if isOutgoingLast && conv.unread == 0 && !conv.subtitle.localizedCaseInsensitiveContains("missed") {
                            Text("✓✓")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Color(hex: 0x0284C7))
                        }

                        Text(conv.subtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(conv.unread > 0 ? StaffTheme.ink : StaffTheme.textMuted)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if conv.unread > 0 {
                        Text("\(conv.unread)")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color(hex: 0x10B981))
                            .clipShape(Capsule())
                    }
                }
            }
        }
        .frame(height: 68)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func roleBadgeChip(for conv: StaffChatConversationItem) -> some View {
        if conv.bookingId > 0 {
            Text("#\(conv.bookingId)")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(StaffTheme.gold)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(StaffTheme.gold.opacity(0.15))
                .clipShape(Capsule())
        } else if conv.peerRole.contains("driver") {
            Text("Driver")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(Color.cyan)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Color.cyan.opacity(0.15))
                .clipShape(Capsule())
        } else if conv.isBroadcast {
            Text("Broadcast")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(StaffTheme.rose)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(StaffTheme.rose.opacity(0.15))
                .clipShape(Capsule())
        } else if conv.isGroup {
            Text("Group")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(Color.purple)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Color.purple.opacity(0.18))
                .clipShape(Capsule())
        } else {
            Text("Client")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(StaffTheme.emerald)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(StaffTheme.emerald.opacity(0.14))
                .clipShape(Capsule())
        }
    }

    private func togglePin(_ conv: StaffChatConversationItem) {
        let newState = !conv.isPinned
        UserDefaults.standard.set(newState, forKey: "staff_chat_pin_\(conv.id)")
        if let idx = conversations.firstIndex(where: { $0.id == conv.id }) {
            conversations[idx].isPinned = newState
        }
        Task {
            _ = try? await StaffAPIClient.shared.post("messenger/conversations/\(conv.uuid)/pin", body: ["pinned": newState])
        }
    }

    private func toggleMute(_ conv: StaffChatConversationItem) {
        let newState = !conv.isMuted
        UserDefaults.standard.set(newState, forKey: "staff_chat_mute_\(conv.id)")
        if let idx = conversations.firstIndex(where: { $0.id == conv.id }) {
            conversations[idx].isMuted = newState
        }
        Task {
            _ = try? await StaffAPIClient.shared.post("messenger/conversations/\(conv.uuid)/mute", body: ["muted": newState])
        }
    }

    private func saveCustomAlias(_ conv: StaffChatConversationItem, alias: String) {
        let clean = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(clean, forKey: "staff_chat_alias_\(conv.id)")
        if let idx = conversations.firstIndex(where: { $0.id == conv.id }), !clean.isEmpty {
            conversations[idx].title = clean
        }
        Task {
            _ = try? await StaffAPIClient.shared.post("messenger/conversations/\(conv.uuid)/rename", body: ["title": clean, "alias": clean])
        }
    }

    private func setCustomTag(_ conv: StaffChatConversationItem, tag: String) {
        UserDefaults.standard.set(tag, forKey: "staff_chat_tag_\(conv.id)")
        if let idx = conversations.firstIndex(where: { $0.id == conv.id }) {
            conversations[idx].customTag = tag
        }
        if tag.lowercased() == "blocked" {
            StaffModerationStore.setBlocked(
                blocked: true,
                userId: conv.peerUserId,
                convKey: conv.id,
                uuid: conv.uuid,
                convId: conv.conversationId
            )
            blockedConvIds = StaffModerationStore.blockedConvIds()
            blockedUserIds = StaffModerationStore.blockedUserIds()
        } else if tag.isEmpty && isBlocked(conv) {
            StaffModerationStore.setBlocked(
                blocked: false,
                userId: conv.peerUserId,
                convKey: conv.id,
                uuid: conv.uuid,
                convId: conv.conversationId
            )
            blockedConvIds = StaffModerationStore.blockedConvIds()
            blockedUserIds = StaffModerationStore.blockedUserIds()
        }
        Task {
            _ = try? await StaffAPIClient.shared.post("messenger/conversations/\(conv.uuid)/tag", body: ["tag": tag])
        }
    }

    private func searchPlatformSpecialists(query: String) async {
        if let res = try? await StaffAPIClient.shared.get("messenger/search", query: ["q": query]) {
            platformSpecialists = res.dictArray("users").isEmpty ? res.dictArray("data") : res.dictArray("users")
        }
    }

    private func markAllConversationsRead() async {
        for idx in conversations.indices {
            conversations[idx].unread = 0
        }
        syncUnreadBadge()
        _ = try? await StaffAPIClient.shared.post("messenger/read", body: ["mark_all": true, "all": true])
    }

    private func loadInbox(silent: Bool) async {
        guard StaffApiClient.isAppInForeground || !silent else { return }
        if !silent && conversations.isEmpty { isLoading = true }
        defer { if !silent { isLoading = false } }

        var merged: [StaffChatConversationItem] = []
        var seenKeys = Set<String>()

        if let res = try? await StaffAPIClient.shared.get("v1/chat/conversations") {
            let list = res.dictArray("data").isEmpty
                ? (res.dictArray("conversations").isEmpty ? res.dict("data")?.dictArray("conversations") ?? [] : res.dictArray("conversations"))
                : res.dictArray("data")
            for raw in list {
                let item = StaffChatConversationItem.parse(raw)
                let key = item.conversationId > 0 ? "id_\(item.conversationId)" : "u_\(item.uuid)"
                if !seenKeys.contains(key) {
                    seenKeys.insert(key)
                    merged.append(item)
                }
            }
        }

        if let res = try? await StaffAPIClient.shared.get("messenger/inbox") {
            let list = res.dictArray("conversations").isEmpty
                ? (res.dict("data")?.dictArray("conversations") ?? res.dictArray("data"))
                : res.dictArray("conversations")
            for raw in list {
                let item = StaffChatConversationItem.parse(raw)
                let key = item.conversationId > 0 ? "id_\(item.conversationId)" : "u_\(item.uuid)"
                if !seenKeys.contains(key) {
                    seenKeys.insert(key)
                    merged.append(item)
                }
            }
        }

        if !merged.isEmpty || conversations.isEmpty {
            conversations = merged
        }
        syncUnreadBadge()

        if !silent {
            if let stRes = try? await StaffAPIClient.shared.get("messenger/status-feed") {
                let loaded = stRes.dictArray("statuses").isEmpty
                    ? (stRes.dictArray("stories").isEmpty ? stRes.dictArray("data") : stRes.dictArray("stories"))
                    : stRes.dictArray("statuses")
                stories = loaded
            }
        }
    }
}

// MARK: - Starred Messages View (Accessible from 3-Dot Overflow Menu)

struct StaffStarredMessagesSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var starredItems: [[String: Any]] = []
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView().tint(StaffTheme.gold)
                } else if starredItems.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "star.circle.fill")
                            .font(.system(size: 46))
                            .foregroundStyle(StaffTheme.gold.opacity(0.65))
                        Text("No Starred Messages")
                            .font(.headline)
                            .foregroundStyle(StaffTheme.ink)
                        Text("Long-press any message inside a chat thread and tap Star to bookmark important booking instructions or addresses.")
                            .font(.caption)
                            .foregroundStyle(StaffTheme.textMuted)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 36)
                    }
                } else {
                    List {
                        ForEach(Array(starredItems.enumerated()), id: \.offset) { _, item in
                            let sender = item.string("sender_name", fallback: item.dict("sender")?.string("name") ?? "Chat")
                            let bodyText = item.string("body", fallback: item.string("message", fallback: "📎 Attachment"))
                            let timeStr = item.string("created_at_human", fallback: item.string("created_at"))
                            let msgKey = item.string("uuid").isEmpty ? "\(item.int("id"))" : item.string("uuid")
                            let convKey = item.string("conversation_uuid", fallback: item.string("conversation_id"))

                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Image(systemName: "star.fill")
                                        .font(.caption2)
                                        .foregroundStyle(StaffTheme.gold)
                                    Text(sender)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(StaffTheme.gold)
                                    Spacer()
                                    Text(timeStr)
                                        .font(.caption2)
                                        .foregroundStyle(StaffTheme.textMuted)
                                }
                                Text(bodyText)
                                    .font(.subheadline)
                                    .foregroundStyle(StaffTheme.ink)
                            }
                            .padding(.vertical, 4)
                            .listRowBackground(StaffTheme.surface)
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    Task {
                                        if !convKey.isEmpty {
                                            _ = try? await StaffAPIClient.shared.post("messenger/conversations/\(convKey)/messages/\(msgKey)/star")
                                        } else {
                                            _ = try? await StaffAPIClient.shared.post("messenger/messages/\(msgKey)/star")
                                        }
                                        await loadStarred()
                                    }
                                } label: {
                                    Label("Unstar", systemImage: "star.slash")
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationTitle("Starred Messages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                await loadStarred()
            }
        }
    }

    private func loadStarred() async {
        isLoading = true
        if let res = try? await StaffAPIClient.shared.get("messenger/starred") {
            starredItems = res.dictArray("messages").isEmpty ? res.dictArray("data") : res.dictArray("messages")
        }
        isLoading = false
    }
}

// MARK: - Chat Thread Display Item (Date Headers + Coalesced Missed Calls + Messages)

private enum StaffThreadRenderItem: Identifiable {
    case dateHeader(String)
    case coalescedMissedCalls(id: String, count: Int, lastTime: String, isVideo: Bool)
    case message(StaffChatMessageItem)

    var id: String {
        switch self {
        case .dateHeader(let d): return "hdr_\(d)"
        case .coalescedMissedCalls(let cid, _, _, _): return "missed_\(cid)"
        case .message(let m): return "msg_\(m.id)"
        }
    }
}

// MARK: - Chat Thread View

struct StaffChatThreadView: View {
    @Environment(StaffAuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var voiceRecorder = StaffVoiceNoteRecorder.shared
    let conversationId: Int
    let conversationUuid: String
    let peerTitle: String
    var peerAvatar: String = ""
    var peerPhone: String = ""
    var peerRole: String = "customer"
    var peerUserId: Int = 0
    var isBroadcastThread: Bool = false

    init(
        conversationId: Int,
        conversationUuid: String,
        peerTitle: String,
        peerAvatar: String = "",
        peerPhone: String = "",
        peerRole: String = "customer",
        peerUserId: Int = 0,
        isBroadcastThread: Bool = false
    ) {
        self.conversationId = conversationId
        self.conversationUuid = conversationUuid
        self.peerTitle = peerTitle
        self.peerAvatar = peerAvatar
        self.peerPhone = peerPhone
        self.peerRole = peerRole
        self.peerUserId = peerUserId
        self.isBroadcastThread = isBroadcastThread
    }

    init(conversation: StaffChatConversationItem) {
        self.conversationId = conversation.conversationId
        self.conversationUuid = conversation.uuid
        self.peerTitle = conversation.title
        self.peerAvatar = conversation.avatar
        self.peerPhone = conversation.peerPhone
        self.peerRole = conversation.peerRole
        self.peerUserId = conversation.peerUserId
        self.isBroadcastThread = conversation.isBroadcast
    }

    @State private var resolvedConvId: Int = 0
    @State private var resolvedUuid: String = ""
    @State private var lockedPeerTitle: String = ""
    @State private var messages: [StaffChatMessageItem] = []
    @State private var lastSyncedMessageId: Int = 0
    @State private var ackedDeliveredIds: Set<String> = []
    @State private var deletedForMeIds: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "deleted_for_me_msg_ids") ?? [])
    @State private var draft = ""
    @State private var isLoading = true
    @State private var isSending = false
    @State private var replyToMessage: StaffChatMessageItem?
    @State private var editingMessage: StaffChatMessageItem?
    @State private var pinnedMessage: StaffChatMessageItem?
    @State private var forwardingMessage: StaffChatMessageItem?
    @State private var showForwardSheet = false
    @State private var showStarredSheet = false
    @State private var showContactProfileSheet = false
    @State private var lightboxItem: StaffLightboxItem?
    @State private var selectedMediaItem: PhotosPickerItem?
    @State private var showPhotoVideoPicker = false
    @State private var showDocumentImporter = false
    @State private var showCameraStudioSheet = false
    @State private var showCreatePollSheet = false
    @State private var showScheduleSheet = false
    @State private var scheduledQueueCount = 0
    @State private var isViewOnceComposer = false
    @State private var showClearOrDeleteDialog = false
    @State private var callStatusBanner: String?
    @State private var showSafetyBanner = false
    @State private var showScrollToBottomButton = false

    // Metered 1-touch Voice Note Recording + Slide Gestures
    @State private var isRecordingVoice = false
    @State private var isVoiceLocked = false
    @State private var isVoicePaused = false
    @State private var voiceSeconds = 0
    @State private var micDragOffset: CGSize = .zero

    private let reactionEmojis = ["❤️", "👍", "😂", "😮", "😢", "🙏"]

    private var draftStorageKey: String {
        let key = !conversationUuid.isEmpty ? conversationUuid : "\(conversationId)"
        return "draft_\(key)"
    }

    private var safetyBannerKey: String {
        let key = !conversationUuid.isEmpty ? conversationUuid : "\(conversationId)"
        return "safety_banner_dismissed_\(key)"
    }

    private var visibleMessages: [StaffChatMessageItem] {
        messages.filter { m in
            !deletedForMeIds.contains(m.uuidOrId) && !deletedForMeIds.contains("\(m.id)")
        }
    }

    private var renderedItems: [StaffThreadRenderItem] {
        var items: [StaffThreadRenderItem] = []
        var currentBucket = ""
        var idx = 0
        let list = visibleMessages
        while idx < list.count {
            let m = list[idx]
            if m.dateBucketLabel != currentBucket && !m.dateBucketLabel.isEmpty {
                currentBucket = m.dateBucketLabel
                items.append(.dateHeader(currentBucket))
            }
            if m.isMissedCallBubble {
                var count = 1
                var lastTime = m.time
                let isVid = m.body.localizedCaseInsensitiveContains("video") || m.type.contains("video")
                while idx + count < list.count && list[idx + count].isMissedCallBubble && list[idx + count].dateBucketLabel == m.dateBucketLabel {
                    lastTime = list[idx + count].time
                    count += 1
                }
                if count > 1 {
                    items.append(.coalescedMissedCalls(id: "\(m.id)", count: count, lastTime: lastTime, isVideo: isVid))
                    idx += count
                    continue
                }
            }
            items.append(.message(m))
            idx += 1
        }
        return items
    }

    private func isDocumentAttachment(_ url: String) -> Bool {
        let lower = url.lowercased()
        return [".pdf", ".doc", ".docx", ".xls", ".xlsx", ".csv", ".txt", ".zip"].contains { lower.hasSuffix($0) || lower.contains("\($0)?") }
    }

    private func isInternalMetadataAttachment(_ url: String) -> Bool {
        let lower = url.lowercased()
        return lower.hasSuffix(".json") || lower.contains("metadata") || lower.contains("internal_log")
    }

    var body: some View {
        VStack(spacing: 0) {
            if let banner = callStatusBanner {
                HStack {
                    Image(systemName: "phone.wave.2.fill").foregroundStyle(.white)
                    Text(banner).font(.caption.weight(.bold)).foregroundStyle(.white)
                    Spacer()
                    Button("Dismiss") { callStatusBanner = nil }
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white.opacity(0.8))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(StaffTheme.emerald)
            }

            if let pinned = pinnedMessage {
                HStack(spacing: 8) {
                    Image(systemName: "pin.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(StaffTheme.gold)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Pinned Message")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundStyle(StaffTheme.gold)
                        Text(pinned.body.isEmpty ? "📎 Attachment" : pinned.body)
                            .font(.caption)
                            .foregroundStyle(StaffTheme.ink)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        pinnedMessage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(StaffTheme.surfaceElevated)
                .overlay(Rectangle().frame(height: 1).foregroundStyle(StaffTheme.border), alignment: .bottom)
            }

            if showSafetyBanner && visibleMessages.count <= 1 && !visibleMessages.contains(where: { $0.isMe }) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                        .font(.subheadline)
                        .foregroundStyle(StaffTheme.gold)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("First-time safety check")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Text("Keep all bookings, address coordination, and payments inside Lipslay for 100% protection.")
                            .font(.caption2)
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                    Spacer()
                    Button {
                        UserDefaults.standard.set(true, forKey: safetyBannerKey)
                        withAnimation { showSafetyBanner = false }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                }
                .padding(12)
                .background(StaffTheme.surfaceElevated)
                .overlay(Rectangle().frame(height: 1).foregroundStyle(StaffTheme.border), alignment: .bottom)
            }

            if isLoading && visibleMessages.isEmpty {
                Spacer()
                ProgressView().tint(StaffTheme.rose)
                Spacer()
            } else if visibleMessages.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    StaffAvatarView(url: peerAvatar, name: lockedPeerTitle.isEmpty ? peerTitle : lockedPeerTitle, size: 64)
                    Text("Chat with \(lockedPeerTitle.isEmpty ? peerTitle : lockedPeerTitle)")
                        .font(.headline)
                        .foregroundStyle(StaffTheme.ink)
                    Text("Send a message, photo, video, document, location, or voice note below.")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 40)
                }
                .onTapGesture { showContactProfileSheet = true }
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ZStack(alignment: .bottomTrailing) {
                        ScrollView {
                            LazyVStack(spacing: 10) {
                                ForEach(renderedItems) { rItem in
                                    switch rItem {
                                    case .dateHeader(let label):
                                        Text(label)
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(StaffTheme.textMuted)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 4)
                                            .background(StaffTheme.surfaceElevated.opacity(0.85))
                                            .clipShape(Capsule())
                                            .padding(.vertical, 4)
                                    case .coalescedMissedCalls(_, let count, let lastTime, let isVideo):
                                        HStack(spacing: 8) {
                                            Image(systemName: isVideo ? "video.slash.fill" : "phone.arrow.down.left.fill")
                                                .foregroundStyle(.red)
                                            Text("\(count) Missed \(isVideo ? "Video" : "Audio") Calls • \(lastTime)")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(StaffTheme.ink)
                                            Button("Call Back") {
                                                Task { await startCall(type: isVideo ? "video" : "audio") }
                                            }
                                            .font(.caption2.weight(.heavy))
                                            .foregroundStyle(.black)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 4)
                                            .background(StaffTheme.gold)
                                            .clipShape(Capsule())
                                        }
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(Color.red.opacity(0.16))
                                        .clipShape(Capsule())
                                    case .message(let m):
                                        messageBubble(m)
                                            .id(rItem.id)
                                    }
                                }
                            }
                            .padding(16)
                        }
                        .onChange(of: visibleMessages.count) { _, _ in
                            if let lastId = renderedItems.last?.id {
                                withAnimation { proxy.scrollTo(lastId, anchor: .bottom) }
                            }
                        }

                        if visibleMessages.count > 8 || showScrollToBottomButton {
                            Button {
                                if let lastId = renderedItems.last?.id {
                                    withAnimation { proxy.scrollTo(lastId, anchor: .bottom) }
                                }
                            } label: {
                                Image(systemName: "chevron.down")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(StaffTheme.ink)
                                    .frame(width: 34, height: 34)
                                    .background(StaffTheme.surfaceElevated.opacity(0.92))
                                    .clipShape(Circle())
                                    .overlay(Circle().stroke(StaffTheme.border, lineWidth: 1))
                                    .shadow(radius: 4)
                            }
                            .padding(.trailing, 14)
                            .padding(.bottom, 12)
                        }
                    }
                }
            }

            if let editTarget = editingMessage {
                HStack(spacing: 8) {
                    Rectangle()
                        .fill(StaffTheme.gold)
                        .frame(width: 3, height: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Editing message (15-min window)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(StaffTheme.gold)
                        Text(editTarget.body)
                            .font(.caption)
                            .foregroundStyle(StaffTheme.ink)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        editingMessage = nil
                        draft = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(StaffTheme.surfaceElevated)
            } else if let reply = replyToMessage {
                HStack(spacing: 8) {
                    Rectangle()
                        .fill(StaffTheme.rose)
                        .frame(width: 3, height: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Replying to message")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(StaffTheme.rose)
                        Text(reply.body)
                            .font(.caption)
                            .foregroundStyle(StaffTheme.ink)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        replyToMessage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(StaffTheme.surfaceElevated)
            }

            if isRecordingVoice {
                staffVoiceRecordingOverlayBar
            }

            if scheduledQueueCount > 0 {
                Button {
                    showScheduleSheet = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "calendar.badge.clock")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffTheme.gold)
                        Text("\(scheduledQueueCount) scheduled message\(scheduledQueueCount == 1 ? "" : "s") queued")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(StaffTheme.ink)
                        Spacer()
                        Text("View / Cancel")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(StaffTheme.gold)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(StaffTheme.surfaceElevated)
                    .overlay(Rectangle().frame(height: 1).foregroundStyle(StaffTheme.border), alignment: .top)
                }
                .buttonStyle(.plain)
            }

            // Composer Bar: Attachment `+` Menu + Camera + View-Once + TextField + Hold/Slide Mic / Send
            HStack(spacing: 8) {
                Menu {
                    Button {
                        showCameraStudioSheet = true
                    } label: {
                        Label("Camera Studio (0.5x–3x Photo & Video)", systemImage: "camera.fill")
                    }
                    Button {
                        showPhotoVideoPicker = true
                    } label: {
                        Label("Photo & Video Gallery (720p MP4)", systemImage: "photo.on.rectangle.angled")
                    }
                    Button {
                        showDocumentImporter = true
                    } label: {
                        Label("Document / PDF Attachment", systemImage: "doc.fill")
                    }
                    Button {
                        Task { await sendLiveLocationMessage() }
                    } label: {
                        Label("Share Live Location", systemImage: "location.fill")
                    }
                    Divider()
                    Button {
                        showCreatePollSheet = true
                    } label: {
                        Label("Create Poll", systemImage: "chart.bar.doc.horizontal")
                    }
                    Button {
                        showScheduleSheet = true
                    } label: {
                        Label("Schedule Send", systemImage: "calendar.badge.clock")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .heavy))
                        .foregroundStyle(.black)
                        .frame(width: 34, height: 34)
                        .background(StaffTheme.gold)
                        .clipShape(Circle())
                }

                Button {
                    showCameraStudioSheet = true
                } label: {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(StaffTheme.rose)
                        .clipShape(Circle())
                }

                Button {
                    isViewOnceComposer.toggle()
                } label: {
                    Image(systemName: isViewOnceComposer ? "1.circle.fill" : "1.circle")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(isViewOnceComposer ? .black : StaffTheme.gold)
                        .frame(width: 30, height: 30)
                        .background(isViewOnceComposer ? StaffTheme.gold : StaffTheme.surfaceElevated)
                        .clipShape(Circle())
                }
                .accessibilityLabel("View Once Toggle")

                TextField("Message...", text: $draft)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(StaffTheme.surfaceElevated)
                    .foregroundStyle(StaffTheme.ink)
                    .clipShape(Capsule())
                    .onChange(of: draft) { _, newValue in
                        if editingMessage == nil {
                            UserDefaults.standard.set(newValue, forKey: draftStorageKey)
                        }
                    }

                if draft.trimmingCharacters(in: .whitespaces).isEmpty && editingMessage == nil {
                    ZStack {
                        Image(systemName: isVoiceLocked ? "lock.fill" : "mic.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(isRecordingVoice ? .white : StaffTheme.ink)
                            .frame(width: 40, height: 40)
                            .background(isRecordingVoice ? StaffTheme.rose : StaffTheme.surfaceElevated)
                            .clipShape(Circle())
                            .offset(x: min(0, micDragOffset.width * 0.35), y: min(0, micDragOffset.height * 0.35))
                    }
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if !isRecordingVoice {
                                    isRecordingVoice = true
                                    isVoiceLocked = false
                                    isVoicePaused = false
                                    voiceSeconds = 0
                                    StaffVoiceNoteRecorder.shared.beginRecording()
                                }
                                micDragOffset = value.translation
                                if value.translation.width < -85 && !isVoiceLocked {
                                    // Slide left to cancel
                                    StaffVoiceNoteRecorder.shared.cancelRecording()
                                    isRecordingVoice = false
                                    micDragOffset = .zero
                                    voiceSeconds = 0
                                } else if value.translation.height < -55 && !isVoiceLocked {
                                    // Slide up to lock hands-free
                                    isVoiceLocked = true
                                    micDragOffset = .zero
                                }
                            }
                            .onEnded { _ in
                                micDragOffset = .zero
                                guard isRecordingVoice else { return }
                                if !isVoiceLocked {
                                    if voiceSeconds < 1 {
                                        // Quick tap enters hands-free locked mode so 1-tap users can also record cleanly
                                        isVoiceLocked = true
                                    } else {
                                        let dur = max(1, voiceSeconds)
                                        let data = StaffVoiceNoteRecorder.shared.finishRecording()
                                        isRecordingVoice = false
                                        voiceSeconds = 0
                                        if let audioData = data {
                                            Task { await sendVoiceNoteAttachment(data: audioData, durationSeconds: dur) }
                                        }
                                    }
                                }
                            }
                    )
                } else {
                    Button {
                        Task { await sendOrSaveEditMessage() }
                    } label: {
                        if isSending {
                            ProgressView().tint(.white)
                                .frame(width: 40, height: 40)
                        } else {
                            Image(systemName: editingMessage != nil ? "checkmark" : "paperplane.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(draft.trimmingCharacters(in: .whitespaces).isEmpty ? StaffTheme.textMuted : .white)
                                .frame(width: 40, height: 40)
                                .background(draft.trimmingCharacters(in: .whitespaces).isEmpty ? StaffTheme.surfaceElevated : StaffTheme.rose)
                                .clipShape(Circle())
                        }
                    }
                    .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || isSending)
                }
            }
            .padding(12)
            .background(StaffTheme.surface)
        }
        .background(StaffTheme.background.ignoresSafeArea())
        .navigationTitle(lockedPeerTitle.isEmpty ? peerTitle : lockedPeerTitle)
        .navigationBarTitleDisplayMode(.inline)
        .photosPicker(
            isPresented: $showPhotoVideoPicker,
            selection: $selectedMediaItem,
            matching: .any(of: [.images, .videos])
        )
        .onChange(of: selectedMediaItem) { _, newItem in
            guard let newItem else { return }
            let viewOnceFlag = isViewOnceComposer
            isViewOnceComposer = false
            Task {
                await handlePickedGalleryItem(newItem, isViewOnce: viewOnceFlag)
                selectedMediaItem = nil
            }
        }
        .fileImporter(
            isPresented: $showDocumentImporter,
            allowedContentTypes: [.pdf, .plainText, .commaSeparatedText, .zip, .data],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let fileURL = urls.first {
                Task { await sendDocumentFile(url: fileURL) }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showContactProfileSheet = true
                } label: {
                    Image(systemName: "person.crop.circle")
                        .foregroundStyle(StaffTheme.gold)
                }
                Button {
                    Task { await startCall(type: "audio") }
                } label: {
                    Image(systemName: "phone.fill")
                        .foregroundStyle(StaffTheme.ink)
                }
                Button {
                    Task { await startCall(type: "video") }
                } label: {
                    Image(systemName: "video.fill")
                        .foregroundStyle(StaffTheme.gold)
                }
                Menu {
                    Button {
                        showContactProfileSheet = true
                    } label: {
                        Label("View Contact Profile", systemImage: "person.crop.rectangle")
                    }
                    Button {
                        showStarredSheet = true
                    } label: {
                        Label("Starred Messages", systemImage: "star.fill")
                    }
                    Button {
                        var archived = Set(UserDefaults.standard.stringArray(forKey: "archived_conv_ids") ?? [])
                        let key = !resolvedUuid.isEmpty ? resolvedUuid : "\(resolvedConvId)"
                        let nowArchived: Bool
                        if archived.contains(key) {
                            archived.remove(key)
                            nowArchived = false
                        } else {
                            archived.insert(key)
                            nowArchived = true
                        }
                        UserDefaults.standard.set(Array(archived), forKey: "archived_conv_ids")
                        Task {
                            _ = try? await StaffAPIClient.shared.post("messenger/conversations/\(key)/clear-archive", body: [
                                "action": nowArchived ? "archive" : "unarchive",
                                "archived": nowArchived
                            ])
                        }
                    } label: {
                        Label("Archive / Unarchive Chat", systemImage: "archivebox")
                    }
                    Divider()
                    Menu("Report User") {
                        ForEach(["Spam", "Inappropriate Content", "Harassment or Abuse"], id: \.self) { reason in
                            Button(reason) {
                                reportThreadPeer(reason: reason)
                            }
                        }
                    }
                    let currentlyBlocked = isThreadPeerBlocked
                    Button(role: currentlyBlocked ? nil : .destructive) {
                        toggleBlockThreadPeer()
                    } label: {
                        Label(currentlyBlocked ? "Unblock User" : "Block User", systemImage: "hand.raised.fill")
                    }
                    Divider()
                    Button(role: .destructive) {
                        showClearOrDeleteDialog = true
                    } label: {
                        Label("Clear / Delete Chat", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundStyle(StaffTheme.ink)
                }
            }
        }
        .confirmationDialog("Clear or Delete Chat?", isPresented: $showClearOrDeleteDialog, titleVisibility: .visible) {
            Button("Clear Messages (Keep Thread)") {
                messages.removeAll()
                Task {
                    let idStr = !resolvedUuid.isEmpty ? resolvedUuid : "\(resolvedConvId)"
                    _ = try? await StaffAPIClient.shared.post("messenger/conversations/\(idStr)/clear-archive", body: [
                        "action": "clear"
                    ])
                }
            }
            Button("Delete Conversation", role: .destructive) {
                Task {
                    let idStr = resolvedConvId > 0 ? "\(resolvedConvId)" : resolvedUuid
                    if (try? await StaffAPIClient.shared.delete("messenger/conversations/\(idStr)")) == nil {
                        _ = try? await StaffAPIClient.shared.delete("v1/chat/conversations/\(idStr)")
                    }
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showContactProfileSheet) {
            StaffContactProfileSheet(
                peerUserId: peerUserId,
                peerName: lockedPeerTitle.isEmpty ? peerTitle : lockedPeerTitle,
                peerAvatar: peerAvatar,
                peerPhone: peerPhone,
                peerRole: peerRole,
                convKey: threadConvKey,
                conversationUuid: !resolvedUuid.isEmpty ? resolvedUuid : conversationUuid,
                conversationId: resolvedConvId > 0 ? resolvedConvId : conversationId,
                onBlockedPeer: {
                    dismiss()
                }
            )
        }
        .sheet(isPresented: $showStarredSheet) {
            StaffStarredMessagesSheet()
        }
        .sheet(isPresented: $showForwardSheet) {
            if let fwd = forwardingMessage {
                StaffForwardMessagePickerSheet(messageText: fwd.body)
            }
        }
        .sheet(item: $lightboxItem) { item in
            StaffMediaLightboxSheet(url: item.url, title: item.title)
        }
        .fullScreenCover(isPresented: $showCameraStudioSheet) {
            StaffCameraStudioSheet(
                title: "Chat Camera Studio",
                mode: .photoAndVideo,
                allowViewOnceToggle: true
            ) { captured in
                Task { await sendCapturedMedia(captured) }
            }
        }
        .sheet(isPresented: $showCreatePollSheet) {
            StaffCreatePollSheet { question, options, allowMultiple in
                Task {
                    await sendPollMessage(question: question, options: options, allowMultiple: allowMultiple)
                }
            }
        }
        .sheet(isPresented: $showScheduleSheet) {
            StaffScheduleMessageSheet(
                initialText: draft,
                conversationId: resolvedConvId > 0 ? resolvedConvId : conversationId,
                conversationUuid: !resolvedUuid.isEmpty ? resolvedUuid : conversationUuid,
                peerTitle: lockedPeerTitle.isEmpty ? peerTitle : lockedPeerTitle,
                isBroadcastThread: isBroadcastThread,
                onScheduled: { usedDraftText in
                    if usedDraftText == draft.trimmingCharacters(in: .whitespacesAndNewlines) {
                        draft = ""
                        UserDefaults.standard.removeObject(forKey: draftStorageKey)
                    }
                    refreshScheduledCount()
                },
                onQueueChanged: {
                    refreshScheduledCount()
                }
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: .staffSoketiChatEventReceived)) { _ in
            if StaffApiClient.isAppInForeground {
                Task { await loadMessages(showSpinner: false, deltaOnly: true) }
            }
        }
        .task(id: isRecordingVoice) {
            guard isRecordingVoice else { return }
            while isRecordingVoice && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if isRecordingVoice && !isVoicePaused {
                    voiceSeconds += 1
                }
            }
        }
        .task {
            resolvedConvId = conversationId
            resolvedUuid = conversationUuid
            if lockedPeerTitle.isEmpty {
                lockedPeerTitle = peerTitle
            }
            if draft.isEmpty {
                draft = UserDefaults.standard.string(forKey: draftStorageKey) ?? ""
            }
            showSafetyBanner = !UserDefaults.standard.bool(forKey: safetyBannerKey)
            refreshScheduledCount()
            await StaffSoketiRealtimeClient.shared.connectIfNeeded()
            StaffSoketiRealtimeClient.shared.subscribeConversation(conversationId: resolvedConvId, uuid: resolvedUuid)
            await loadMessages(showSpinner: true, deltaOnly: false)
            await markAsRead()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_500_000_000)
                if Task.isCancelled { break }
                guard StaffApiClient.isAppInForeground && StaffSessionStore.shared.isLoggedIn else { continue }
                let dispatched = await StaffScheduledOutboxStore.dispatchDueMessages()
                if dispatched > 0 {
                    refreshScheduledCount()
                    await loadMessages(showSpinner: false, deltaOnly: false)
                } else {
                    await loadMessages(showSpinner: false, deltaOnly: true)
                }
            }
        }
    }

    @ViewBuilder
    private var staffVoiceRecordingOverlayBar: some View {
        HStack(spacing: 10) {
            Button {
                StaffVoiceNoteRecorder.shared.cancelRecording()
                isRecordingVoice = false
                isVoiceLocked = false
                isVoicePaused = false
                voiceSeconds = 0
            } label: {
                Image(systemName: "trash.fill")
                    .foregroundStyle(.red)
                    .frame(width: 34, height: 34)
                    .background(Color.red.opacity(0.15))
                    .clipShape(Circle())
            }

            HStack(spacing: 2.5) {
                ForEach(Array(voiceRecorder.liveWaveformLevels.enumerated()), id: \.offset) { _, barHeight in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(isVoicePaused ? StaffTheme.textMuted : StaffTheme.rose)
                        .frame(width: 2.5, height: isVoicePaused ? 6.0 : barHeight)
                }
            }

            Text(String(format: "%d:%02d", voiceSeconds / 60, voiceSeconds % 60))
                .font(.caption.monospacedDigit().weight(.bold))
                .foregroundStyle(StaffTheme.ink)

            if !isVoiceLocked {
                Text("← Slide to cancel • ↑ Lock")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(StaffTheme.textMuted)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                isVoiceLocked.toggle()
            } label: {
                Image(systemName: isVoiceLocked ? "lock.fill" : "lock.open.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(isVoiceLocked ? StaffTheme.gold : StaffTheme.ink)
                    .frame(width: 32, height: 32)
                    .background(StaffTheme.surfaceElevated)
                    .clipShape(Circle())
            }

            Button {
                isVoicePaused.toggle()
                StaffVoiceNoteRecorder.shared.pauseOrResume(paused: isVoicePaused)
            } label: {
                Image(systemName: isVoicePaused ? "play.fill" : "pause.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(StaffTheme.ink)
                    .frame(width: 32, height: 32)
                    .background(StaffTheme.surfaceElevated)
                    .clipShape(Circle())
            }

            Button {
                let dur = max(1, voiceSeconds)
                let recordedData = StaffVoiceNoteRecorder.shared.finishRecording()
                isRecordingVoice = false
                isVoiceLocked = false
                isVoicePaused = false
                voiceSeconds = 0
                if let audioData = recordedData {
                    Task { await sendVoiceNoteAttachment(data: audioData, durationSeconds: dur) }
                }
            } label: {
                Image(systemName: "paperplane.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(StaffTheme.rose)
                    .clipShape(Circle())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(StaffTheme.surfaceElevated)
    }

    @ViewBuilder
    private func messageBubble(_ m: StaffChatMessageItem) -> some View {
        HStack {
            if m.isMe { Spacer(minLength: 48) }
            VStack(alignment: m.isMe ? .trailing : .leading, spacing: 4) {
                if !m.replyToSnippet.isEmpty {
                    Text(m.replyToSnippet)
                        .font(.caption2)
                        .foregroundStyle(m.isMe ? Color.white.opacity(0.88) : StaffTheme.ink.opacity(0.88))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(m.isMe ? Color.black.opacity(0.22) : StaffTheme.ink.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                let resolvedMediaUrl = (!m.mediaUrl.isEmpty && !isInternalMetadataAttachment(m.mediaUrl) && !m.isDeleted)
                    ? (m.mediaUrl.hasPrefix("http") ? m.mediaUrl : "https://lipslay.ae/\(m.mediaUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/")))")
                    : ""
                let isAudioBubble = !resolvedMediaUrl.isEmpty && StaffChatMediaKindHelper.isAudio(resolvedMediaUrl, type: m.type)

                if m.isViewOnce && !m.isDeleted {
                    viewOnceMessagePill(m)
                } else if !resolvedMediaUrl.isEmpty {
                    if isDocumentAttachment(resolvedMediaUrl) {
                        if let docUrl = URL(string: resolvedMediaUrl) {
                            Link(destination: docUrl) {
                                HStack(spacing: 10) {
                                    Image(systemName: "doc.richtext.fill")
                                        .font(.title3)
                                        .foregroundStyle(StaffTheme.gold)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(docUrl.lastPathComponent.isEmpty ? "Document Attachment" : docUrl.lastPathComponent)
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(StaffTheme.ink)
                                            .lineLimit(1)
                                        Text("Tap to open document")
                                            .font(.system(size: 10))
                                            .foregroundStyle(StaffTheme.textMuted)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.down.circle.fill")
                                        .foregroundStyle(StaffTheme.gold)
                                }
                                .padding(12)
                                .frame(maxWidth: 240)
                                .background(StaffTheme.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(StaffTheme.border, lineWidth: 1))
                            }
                        }
                    } else if isAudioBubble {
                        StaffVoiceNoteBubbleView(
                            urlString: resolvedMediaUrl,
                            isMe: m.isMe,
                            label: m.body.isEmpty ? "Voice Note" : m.body
                        )
                    } else if StaffChatMediaKindHelper.isVideo(resolvedMediaUrl, type: m.type) {
                        Button {
                            lightboxItem = StaffLightboxItem(url: resolvedMediaUrl, title: m.senderName.isEmpty ? "Video" : m.senderName)
                        } label: {
                            ZStack {
                                LinearGradient(
                                    colors: [Color.black.opacity(0.72), Color.black.opacity(0.92)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                VStack(spacing: 8) {
                                    Image(systemName: "play.circle.fill")
                                        .font(.system(size: 42))
                                        .foregroundStyle(StaffTheme.gold)
                                    Text("Tap to Play Video")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                }
                            }
                            .frame(width: 215, height: 145)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(StaffTheme.gold.opacity(0.35), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    } else if let url = URL(string: resolvedMediaUrl) {
                        Button {
                            lightboxItem = StaffLightboxItem(url: resolvedMediaUrl, title: m.senderName)
                        } label: {
                            AsyncImage(url: url) { phase in
                                if case .success(let img) = phase {
                                    img.resizable().scaledToFill()
                                } else {
                                    ZStack {
                                        StaffTheme.surfaceElevated
                                        Image(systemName: "photo")
                                            .foregroundStyle(StaffTheme.gold)
                                    }
                                }
                            }
                            .frame(maxWidth: 220, maxHeight: 220)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                    }
                }

                if m.isStructuredBookingCard {
                    structuredBookingCardBubble(m)
                } else if m.isPollMessage && !m.isDeleted {
                    pollMessageBubble(m)
                } else if !m.isViewOnce && !m.body.isEmpty && !isAudioBubble {
                    Text(m.body)
                        .font(.subheadline)
                        .italic(m.isDeleted)
                        .foregroundStyle(m.isDeleted ? StaffTheme.textMuted : (m.isMe ? .white : StaffTheme.ink))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(m.isDeleted ? StaffTheme.surfaceElevated.opacity(0.55) : (m.isMe ? (m.isFailed ? StaffTheme.rose.opacity(0.75) : StaffTheme.rose) : StaffTheme.surfaceElevated))
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .onTapGesture {
                            if m.isFailed {
                                Task { await retryFailedMessage(m) }
                            }
                        }
                }

                HStack(spacing: 5) {
                    if m.isStarred {
                        Image(systemName: "star.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(StaffTheme.gold)
                    }
                    if !m.reactions.isEmpty {
                        HStack(spacing: 2) {
                            ForEach(m.reactions, id: \.self) { emoji in
                                Text(emoji).font(.caption2)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(StaffTheme.surfaceElevated)
                        .clipShape(Capsule())
                    }
                    if m.isEdited && !m.isDeleted {
                        Text("Edited")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                    Text(m.time)
                        .font(.system(size: 10))
                        .foregroundStyle(StaffTheme.textMuted)
                    if m.isMe && !m.isDeleted {
                        if m.isFailed {
                            Button {
                                Task { await retryFailedMessage(m) }
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "exclamationmark.circle.fill")
                                        .font(.system(size: 12, weight: .bold))
                                    Text("Tap to retry")
                                        .font(.system(size: 10, weight: .bold))
                                }
                                .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                        } else if m.isRead {
                            // 3-Stage Read Receipts: ✓ Sent | grey ✓✓ Delivered | #0284C7 ✓✓ Read
                            Text("✓✓")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Color(hex: 0x0284C7))
                        } else if m.isDelivered {
                            Text("✓✓")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(StaffTheme.textMuted)
                        } else {
                            Text("✓")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(StaffTheme.textMuted)
                        }
                    }
                }
            }
            .contextMenu {
                if !m.isDeleted {
                    Button {
                        replyToMessage = m
                    } label: {
                        Label("Reply", systemImage: "arrowshape.turn.up.left")
                    }
                    if m.canEditWithin15Min {
                        Button {
                            editingMessage = m
                            draft = m.body
                        } label: {
                            Label("Edit Message", systemImage: "pencil")
                        }
                    }
                    Button {
                        forwardingMessage = m
                        showForwardSheet = true
                    } label: {
                        Label("Forward Message", systemImage: "arrowshape.turn.up.right")
                    }
                    Button {
                        pinnedMessage = (pinnedMessage?.id == m.id) ? nil : m
                        Task {
                            let convKeyStr = !resolvedUuid.isEmpty ? resolvedUuid : "\(resolvedConvId)"
                            _ = try? await StaffAPIClient.shared.post("messenger/conversations/\(convKeyStr)/messages/\(m.uuidOrId)/pin")
                        }
                    } label: {
                        Label(pinnedMessage?.id == m.id ? "Unpin Message" : "Pin Message", systemImage: "pin")
                    }
                    ForEach(reactionEmojis, id: \.self) { emoji in
                        Button("React \(emoji)") {
                            Task { await reactToMessage(m, emoji: emoji) }
                        }
                    }
                    Button {
                        Task { await toggleStarMessage(m) }
                    } label: {
                        Label(m.isStarred ? "Unstar" : "Star Message", systemImage: "star")
                    }
                    Button {
                        UIPasteboard.general.string = m.body
                    } label: {
                        Label("Copy Text", systemImage: "doc.on.doc")
                    }
                }
                Button(role: .destructive) {
                    Task { await deleteMessageForMe(m) }
                } label: {
                    Label("Delete for Me", systemImage: "eye.slash")
                }
                if m.isMe && !m.isDeleted {
                    Button(role: .destructive) {
                        Task { await deleteMessageForEveryone(m) }
                    } label: {
                        Label("Delete for Everyone", systemImage: "trash")
                    }
                }
            }
            if !m.isMe { Spacer(minLength: 48) }
        }
    }

    @ViewBuilder
    private func viewOnceMessagePill(_ m: StaffChatMessageItem) -> some View {
        if m.isViewOnceOpened {
            HStack(spacing: 8) {
                Image(systemName: "circle.dashed")
                    .font(.subheadline)
                    .foregroundStyle(StaffTheme.textMuted)
                Text("Opened")
                    .font(.subheadline.italic())
                    .foregroundStyle(StaffTheme.textMuted)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(StaffTheme.surfaceElevated.opacity(0.6))
            .clipShape(Capsule())
        } else if m.isMe {
            HStack(spacing: 8) {
                Image(systemName: "1.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.white)
                Text(m.type == "video" ? "Video (View Once)" : "Photo (View Once)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(StaffTheme.rose)
            .clipShape(Capsule())
        } else {
            Button {
                Task { await consumeViewOnceMessage(m) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "1.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(StaffTheme.gold)
                    Text(m.type == "video" ? "Tap to View Video Once" : "Tap to View Photo Once")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(StaffTheme.surfaceElevated)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(StaffTheme.gold.opacity(0.65), lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
    }

    private func consumeViewOnceMessage(_ m: StaffChatMessageItem) async {
        let fullUrl = m.mediaUrl.hasPrefix("http")
            ? m.mediaUrl
            : (m.mediaUrl.isEmpty ? "" : "https://lipslay.ae/\(m.mediaUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/")))")

        var resolvedViewOnceUrl = fullUrl
        let convKeyStr = !resolvedUuid.isEmpty ? resolvedUuid : "\(resolvedConvId)"
        if let res = try? await StaffAPIClient.shared.post("messenger/conversations/\(convKeyStr)/messages/\(m.uuidOrId)/consume-view-once") {
            let serverUrl = res.string("media_url", fallback: res.dict("data")?.string("media_url") ?? "")
            if !serverUrl.isEmpty {
                resolvedViewOnceUrl = serverUrl.hasPrefix("http") ? serverUrl : "https://lipslay.ae/\(serverUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/")))"
            }
        } else if let res = try? await StaffAPIClient.shared.post("messenger/message/\(m.uuidOrId)/consume-view-once") {
            let serverUrl = res.string("media_url", fallback: res.dict("data")?.string("media_url") ?? "")
            if !serverUrl.isEmpty {
                resolvedViewOnceUrl = serverUrl.hasPrefix("http") ? serverUrl : "https://lipslay.ae/\(serverUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/")))"
            }
        }

        if let idx = messages.firstIndex(where: { $0.id == m.id }) {
            messages[idx].isViewOnceOpened = true
        }
        if !resolvedViewOnceUrl.isEmpty {
            lightboxItem = StaffLightboxItem(url: resolvedViewOnceUrl, title: "View Once • \(m.senderName)")
        }
    }

    // LOCK-140 + LOCK-143 StructuredBookingCardMessage Bubble (Zero raw tel:// leak — uses In-App Call)
    private func structuredBookingCardBubble(_ m: StaffChatMessageItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "calendar.badge.checkmark")
                    .foregroundStyle(StaffTheme.gold)
                Text("BOOKING CONFIRMED")
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(StaffTheme.gold)
                Spacer()
            }
            Divider().background(StaffTheme.border)
            Text(m.body.replacingOccurrences(of: "*BOOKING CONFIRMED*", with: "").trimmingCharacters(in: .whitespacesAndNewlines))
                .font(.caption)
                .foregroundStyle(StaffTheme.ink)
                .lineSpacing(3)

            Button {
                Task { await startCall(type: "audio") }
            } label: {
                HStack {
                    Image(systemName: "phone.fill")
                    Text("IN-APP CALL CLIENT")
                        .fontWeight(.bold)
                }
                .font(.caption)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(StaffTheme.emerald)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(maxWidth: 270, alignment: .leading)
        .background(StaffTheme.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.gold.opacity(0.45), lineWidth: 1))
    }

    private func pollMessageBubble(_ m: StaffChatMessageItem) -> some View {
        let totalVotes = m.pollVotes.values.reduce(0, +)
        let displayQuestion = m.pollQuestion.isEmpty
            ? (m.body.components(separatedBy: .newlines).first?.replacingOccurrences(of: "📊 Poll:", with: "").trimmingCharacters(in: .whitespacesAndNewlines) ?? "Poll")
            : m.pollQuestion

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "chart.bar.doc.horizontal.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(StaffTheme.gold)
                Text("POLL")
                    .font(.system(size: 10, weight: .black))
                    .foregroundStyle(StaffTheme.gold)
                Spacer()
                Text(m.pollAllowMultiple ? "Multi-Select" : "Single Choice")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(StaffTheme.textMuted)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(StaffTheme.surface)
                    .clipShape(Capsule())
            }

            Text(displayQuestion)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(StaffTheme.ink)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 7) {
                ForEach(Array(m.pollOptions.enumerated()), id: \.offset) { idx, opt in
                    let votesForOpt = m.pollVotes[idx] ?? 0
                    let pct = totalVotes > 0 ? Double(votesForOpt) / Double(totalVotes) : 0
                    let isVoted = m.pollMyVotes.contains(idx)

                    Button {
                        Task { await voteOnPoll(m, optionIndex: idx, optionText: opt) }
                    } label: {
                        ZStack(alignment: .leading) {
                            GeometryReader { geo in
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(isVoted ? StaffTheme.rose.opacity(0.28) : StaffTheme.gold.opacity(0.16))
                                    .frame(width: max(0, geo.size.width * pct))
                            }

                            HStack(spacing: 8) {
                                Image(systemName: isVoted ? "checkmark.circle.fill" : "circle")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(isVoted ? StaffTheme.rose : StaffTheme.gold)
                                Text(opt)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(StaffTheme.ink)
                                    .multilineTextAlignment(.leading)
                                Spacer()
                                if totalVotes > 0 {
                                    Text("\(Int((pct * 100).rounded()))% (\(votesForOpt))")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(isVoted ? StaffTheme.rose : StaffTheme.textMuted)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 9)
                        }
                        .frame(minHeight: 36)
                        .background(StaffTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(isVoted ? StaffTheme.rose : StaffTheme.border, lineWidth: isVoted ? 1.3 : 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            Text("\(totalVotes) total vote\(totalVotes == 1 ? "" : "s") • Tap an option to vote")
                .font(.system(size: 10))
                .foregroundStyle(StaffTheme.textMuted)
        }
        .padding(14)
        .frame(maxWidth: 280, alignment: .leading)
        .background(StaffTheme.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.gold.opacity(0.45), lineWidth: 1))
    }

    private func refreshScheduledCount() {
        let cid = resolvedConvId > 0 ? resolvedConvId : conversationId
        let cuuid = !resolvedUuid.isEmpty ? resolvedUuid : conversationUuid
        scheduledQueueCount = StaffScheduledOutboxStore.items(forConversationId: cid, uuid: cuuid).count
    }

    private func sendPollMessage(question: String, options: [String], allowMultiple: Bool) async {
        let cleanQuestion = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOptions = options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !cleanQuestion.isEmpty, cleanOptions.count >= 2 else { return }

        let numbered = cleanOptions.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        let formattedMessage = "📊 Poll: \(cleanQuestion)\n\(numbered)"
        let pollMeta: [String: Any] = [
            "type": "poll",
            "question": cleanQuestion,
            "options": cleanOptions,
            "allow_multiple": allowMultiple
        ]
        let payload: [String: Any] = [
            "message": formattedMessage,
            "body": formattedMessage,
            "type": "poll",
            "question": cleanQuestion,
            "options": cleanOptions,
            "allow_multiple": allowMultiple,
            "meta": pollMeta,
            "poll": pollMeta
        ]

        let optimistic = StaffChatMessageItem(
            id: Int.random(in: 900000...999999),
            uuid: "",
            senderId: auth.user?.id ?? 0,
            senderName: auth.user?.name ?? "Me",
            body: formattedMessage,
            type: "poll",
            mediaUrl: "",
            time: "Just now",
            createdAtISO: "",
            dateBucketLabel: "Today",
            isMe: true,
            reactions: [],
            replyToSnippet: "",
            isStarred: false,
            pollQuestion: cleanQuestion,
            pollOptions: cleanOptions,
            pollAllowMultiple: allowMultiple
        )
        messages.append(optimistic)

        let sent = await postTextOrPollPayload(payload)
        if sent {
            await loadMessages(showSpinner: false, deltaOnly: false)
        } else if let idx = messages.firstIndex(where: { $0.id == optimistic.id }) {
            messages[idx].isFailed = true
        }
    }

    private func voteOnPoll(_ m: StaffChatMessageItem, optionIndex: Int, optionText: String) async {
        if let idx = messages.firstIndex(where: { $0.id == m.id }) {
            var item = messages[idx]
            if item.pollAllowMultiple {
                if item.pollMyVotes.contains(optionIndex) {
                    item.pollMyVotes.remove(optionIndex)
                    item.pollVotes[optionIndex] = max(0, (item.pollVotes[optionIndex] ?? 1) - 1)
                } else {
                    item.pollMyVotes.insert(optionIndex)
                    item.pollVotes[optionIndex] = (item.pollVotes[optionIndex] ?? 0) + 1
                }
            } else {
                for prev in item.pollMyVotes {
                    item.pollVotes[prev] = max(0, (item.pollVotes[prev] ?? 1) - 1)
                }
                item.pollMyVotes = [optionIndex]
                item.pollVotes[optionIndex] = (item.pollVotes[optionIndex] ?? 0) + 1
            }
            messages[idx] = item
        }

        if let res = try? await StaffAPIClient.shared.post("v1/messenger/polls/\(m.uuidOrId)/vote", body: [
            "option_index": optionIndex,
            "option": optionText
        ]) {
            let root = res.dict("poll") ?? res.dict("data") ?? res
            if let votesArr = root["votes"] as? [Int], let msgIdx = messages.firstIndex(where: { $0.id == m.id }) {
                for (i, c) in votesArr.enumerated() {
                    messages[msgIdx].pollVotes[i] = max(0, c)
                }
            }
        }
    }

    private func loadMessages(showSpinner: Bool, deltaOnly: Bool) async {
        if showSpinner { isLoading = true }
        defer { if showSpinner { isLoading = false } }

        let currentUserId = auth.user?.id ?? 0
        var rawMessages: [[String: Any]] = []

        let idToTry = resolvedConvId > 0 ? "\(resolvedConvId)" : (Int(resolvedUuid) != nil ? resolvedUuid : "")
        var queryParams: [String: String] = ["page": "1"]
        if deltaOnly && lastSyncedMessageId > 0 {
            queryParams["after_id"] = "\(lastSyncedMessageId)"
        }

        if !idToTry.isEmpty, let res = try? await StaffAPIClient.shared.get("v1/chat/conversations/\(idToTry)/messages", query: queryParams) {
            let list = res.dictArray("data").isEmpty
                ? (res.dictArray("messages").isEmpty ? res.dict("data")?.dictArray("messages") ?? [] : res.dictArray("messages"))
                : res.dictArray("data")
            if !list.isEmpty {
                rawMessages = list
            }
        }

        if rawMessages.isEmpty && !resolvedUuid.isEmpty {
            var mQuery: [String: String] = ["limit": "60"]
            if deltaOnly && lastSyncedMessageId > 0 {
                mQuery["after_id"] = "\(lastSyncedMessageId)"
            }
            if let res = try? await StaffAPIClient.shared.get("messenger/conversations/\(resolvedUuid)/messages", query: mQuery) {
                let list = res.dictArray("messages").isEmpty
                    ? (res.dict("data")?.dictArray("messages") ?? res.dictArray("data"))
                    : res.dictArray("messages")
                if !list.isEmpty {
                    rawMessages = list
                }
            }
        }

        guard !rawMessages.isEmpty else { return }

        var parsed = rawMessages.map { StaffChatMessageItem.parse($0, currentUserId: currentUserId) }
        if parsed.count >= 2 && parsed.first!.id > parsed.last!.id {
            parsed.reverse()
        }

        if deltaOnly && lastSyncedMessageId > 0 && !messages.isEmpty {
            var existingMap: [Int: Int] = [:]
            for (i, item) in messages.enumerated() {
                existingMap[item.id] = i
            }
            for item in parsed {
                if let idx = existingMap[item.id] {
                    messages[idx] = item
                } else {
                    // Remove matching optimistic placeholder if same text
                    if item.isMe, let optIdx = messages.firstIndex(where: { $0.id >= 900000 && !$0.isFailed && $0.body == item.body }) {
                        messages.remove(at: optIdx)
                    }
                    messages.append(item)
                }
            }
        } else {
            let failedLocal = messages.filter { $0.isFailed }
            messages = parsed
            for failed in failedLocal where !messages.contains(where: { $0.id == failed.id }) {
                messages.append(failed)
            }
        }

        for m in messages where m.id < 900000 && m.id > lastSyncedMessageId {
            lastSyncedMessageId = m.id
        }

        // Send delivered acknowledgement for incoming undelivered messages
        let pendingDelivered = parsed.filter { !$0.isMe && !$0.isDelivered && !ackedDeliveredIds.contains($0.uuidOrId) }
        let convIdForDelivered = !idToTry.isEmpty ? idToTry : resolvedUuid
        if !pendingDelivered.isEmpty, !convIdForDelivered.isEmpty {
            for m in pendingDelivered {
                ackedDeliveredIds.insert(m.uuidOrId)
            }
            Task {
                _ = try? await StaffAPIClient.shared.post("v1/chat/conversations/\(convIdForDelivered)/delivered")
            }
        }
    }

    private func sendOrSaveEditMessage() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        if let editTarget = editingMessage {
            editingMessage = nil
            draft = ""
            isSending = true
            defer { isSending = false }
            if let idx = messages.firstIndex(where: { $0.id == editTarget.id }) {
                messages[idx].body = text
                messages[idx].isEdited = true
            }
            let key = editTarget.uuidOrId
            var updated = false
            if let _ = try? await StaffAPIClient.shared.put("v1/chat/messages/\(key)", body: ["body": text, "message": text]) {
                updated = true
            }
            if !updated {
                _ = try? await StaffAPIClient.shared.put("messenger/messages/\(key)", body: ["body": text, "message": text])
            }
            return
        }

        await sendMessage()
    }

    private func postTextOrPollPayload(_ payload: [String: Any]) async -> Bool {
        if isBroadcastThread && !resolvedUuid.isEmpty {
            if let res = try? await StaffAPIClient.shared.post("messenger/broadcasts/\(resolvedUuid)/send", body: payload),
               res["ok"] == nil || res.bool("ok", fallback: true) {
                return true
            }
        }
        let idToTry = resolvedConvId > 0 ? "\(resolvedConvId)" : (Int(resolvedUuid) != nil ? resolvedUuid : "")
        if !idToTry.isEmpty {
            if let res = try? await StaffAPIClient.shared.post("v1/chat/conversations/\(idToTry)/messages", body: payload),
               res["ok"] == nil || res.bool("ok", fallback: true) {
                return true
            }
        }
        if !resolvedUuid.isEmpty {
            if let res = try? await StaffAPIClient.shared.post("messenger/conversations/\(resolvedUuid)/messages", body: payload),
               res["ok"] == nil || res.bool("ok", fallback: true) {
                return true
            }
        }
        return false
    }

    private func retryFailedMessage(_ m: StaffChatMessageItem) async {
        guard let idx = messages.firstIndex(where: { $0.id == m.id }) else { return }
        messages[idx].isFailed = false

        var payload: [String: Any]
        if m.isPollMessage {
            let pollMeta: [String: Any] = [
                "type": "poll",
                "question": m.pollQuestion,
                "options": m.pollOptions,
                "allow_multiple": m.pollAllowMultiple
            ]
            payload = [
                "message": m.body,
                "body": m.body,
                "type": "poll",
                "question": m.pollQuestion,
                "options": m.pollOptions,
                "allow_multiple": m.pollAllowMultiple,
                "meta": pollMeta,
                "poll": pollMeta
            ]
        } else {
            payload = [
                "message": m.body,
                "body": m.body,
                "type": "text"
            ]
            if let replyId = m.pendingReplyToId, replyId > 0 {
                payload["reply_to_id"] = replyId
                payload["parent_id"] = replyId
            }
        }

        let sent = await postTextOrPollPayload(payload)
        if sent {
            messages.removeAll { $0.id == m.id }
            await loadMessages(showSpinner: false, deltaOnly: false)
        } else if let failIdx = messages.firstIndex(where: { $0.id == m.id }) {
            messages[failIdx].isFailed = true
        }
    }

    private func sendMessage() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        UserDefaults.standard.removeObject(forKey: draftStorageKey)
        isSending = true
        defer { isSending = false }

        var payload: [String: Any] = [
            "message": text,
            "body": text,
            "type": "text"
        ]
        var pendingReplyId: Int? = nil
        var replySnippet = ""
        if let reply = replyToMessage {
            payload["reply_to_id"] = reply.id
            payload["parent_id"] = reply.id
            pendingReplyId = reply.id
            replySnippet = reply.body
            replyToMessage = nil
        }

        let optimistic = StaffChatMessageItem(
            id: Int.random(in: 900000...999999),
            uuid: "",
            senderId: auth.user?.id ?? 0,
            senderName: auth.user?.name ?? "Me",
            body: text,
            type: "text",
            mediaUrl: "",
            time: "Just now",
            createdAtISO: "",
            dateBucketLabel: "Today",
            isMe: true,
            reactions: [],
            replyToSnippet: replySnippet,
            isStarred: false,
            pendingReplyToId: pendingReplyId
        )
        messages.append(optimistic)

        let sent = await postTextOrPollPayload(payload)
        if sent {
            await loadMessages(showSpinner: false, deltaOnly: false)
        } else if let idx = messages.firstIndex(where: { $0.id == optimistic.id }) {
            messages[idx].isFailed = true
        }
    }

    private func handlePickedGalleryItem(_ item: PhotosPickerItem, isViewOnce: Bool) async {
        let isVideoItem = item.supportedContentTypes.contains { $0.conforms(to: .movie) || $0.conforms(to: .video) }
        if isVideoItem {
            if let rawData = try? await item.loadTransferable(type: Data.self) {
                let rawTempURL = URL(fileURLWithPath: NSTemporaryDirectory())
                    .appendingPathComponent("chat_pick_raw_\(Int(Date().timeIntervalSince1970)).mov")
                try? rawData.write(to: rawTempURL, options: .atomic)
                defer { try? FileManager.default.removeItem(at: rawTempURL) }
                if let transcoded = try? await StaffVideoTranscoder.transcodeTo720pMP4(sourceURL: rawTempURL) {
                    let captured = StaffCapturedMedia(
                        data: transcoded.data,
                        mimeType: "video/mp4",
                        fileName: transcoded.mp4URL.lastPathComponent,
                        isVideo: true,
                        thumbnailData: transcoded.thumbnailData,
                        isViewOnce: isViewOnce
                    )
                    await sendCapturedMedia(captured)
                }
            }
        } else if let data = try? await item.loadTransferable(type: Data.self) {
            await sendImageAttachment(data: data, isViewOnce: isViewOnce)
        }
    }

    private func sendDocumentFile(url: URL) async {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let fileData = try? Data(contentsOf: url), !fileData.isEmpty else { return }

        isSending = true
        defer { isSending = false }

        let fileName = url.lastPathComponent.isEmpty ? "document_\(Int(Date().timeIntervalSince1970)).pdf" : url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        let mime: String
        switch ext {
        case "pdf": mime = "application/pdf"
        case "csv": mime = "text/csv"
        case "txt": mime = "text/plain"
        case "zip": mime = "application/zip"
        default: mime = "application/octet-stream"
        }

        let fields: [String: String] = [
            "type": "document",
            "message": "📄 \(fileName)",
            "body": "📄 \(fileName)"
        ]
        let idToTry = resolvedConvId > 0 ? "\(resolvedConvId)" : (Int(resolvedUuid) != nil ? resolvedUuid : "")
        var sent = false
        if !idToTry.isEmpty {
            if let _ = try? await StaffAPIClient.shared.uploadMultipart(
                "v1/chat/conversations/\(idToTry)/messages",
                fields: fields,
                fileField: "attachments[]",
                fileName: fileName,
                mimeType: mime,
                fileData: fileData
            ) {
                sent = true
            }
        }
        if !sent && !resolvedUuid.isEmpty {
            _ = try? await StaffAPIClient.shared.uploadMultipart(
                "messenger/conversations/\(resolvedUuid)/messages",
                fields: fields,
                fileField: "file",
                fileName: fileName,
                mimeType: mime,
                fileData: fileData
            )
        }
        await loadMessages(showSpinner: false, deltaOnly: false)
    }

    private func sendLiveLocationMessage() async {
        let tracker = StaffLocationTracker.shared
        tracker.requestPermissionsIfNeeded()
        let lat = tracker.lastLatitude != 0 ? tracker.lastLatitude : 25.2048
        let lng = tracker.lastLongitude != 0 ? tracker.lastLongitude : 55.2708
        let mapsLink = "https://maps.google.com/?q=\(String(format: "%.6f,%.6f", lat, lng))"
        draft = "📍 Shared Live Location: \(mapsLink)"
        await sendMessage()
    }

    private func sendCapturedMedia(_ media: StaffCapturedMedia) async {
        let viewOnce = media.isViewOnce || isViewOnceComposer
        isViewOnceComposer = false
        isSending = true
        defer { isSending = false }

        let mediaType = media.isVideo ? "video" : "image"
        let label = viewOnce
            ? (media.isVideo ? "1️⃣ Video (View Once)" : "1️⃣ Photo (View Once)")
            : (media.isVideo ? "🎬 Video" : "📷 Photo")

        var fields: [String: String] = [
            "type": mediaType,
            "message": label,
            "body": label
        ]
        if viewOnce {
            fields["is_view_once"] = "1"
            fields["view_once"] = "1"
        }

        let idToTry = resolvedConvId > 0 ? "\(resolvedConvId)" : (Int(resolvedUuid) != nil ? resolvedUuid : "")
        var sent = false
        if !idToTry.isEmpty {
            if let _ = try? await StaffAPIClient.shared.uploadMultipart(
                "v1/chat/conversations/\(idToTry)/messages",
                fields: fields,
                fileField: "attachments[]",
                fileName: media.fileName,
                mimeType: media.mimeType,
                fileData: media.data
            ) {
                sent = true
            }
        }
        if !sent && !resolvedUuid.isEmpty {
            _ = try? await StaffAPIClient.shared.uploadMultipart(
                "messenger/conversations/\(resolvedUuid)/messages",
                fields: fields,
                fileField: "file",
                fileName: media.fileName,
                mimeType: media.mimeType,
                fileData: media.data
            )
        }
        await loadMessages(showSpinner: false, deltaOnly: false)
    }

    private func sendImageAttachment(data: Data, isViewOnce: Bool = false) async {
        let captured = StaffCapturedMedia(
            data: data,
            mimeType: "image/jpeg",
            fileName: "chat_\(Int(Date().timeIntervalSince1970)).jpg",
            isVideo: false,
            thumbnailData: nil,
            isViewOnce: isViewOnce
        )
        await sendCapturedMedia(captured)
    }

    private func sendVoiceNoteAttachment(data: Data, durationSeconds: Int) async {
        isSending = true
        defer { isSending = false }
        let label = "🎤 Voice Note (\(durationSeconds)s)"
        let fields: [String: String] = [
            "type": "audio",
            "message": label,
            "body": label,
            "duration": "\(durationSeconds)"
        ]
        let fileName = "voice_\(Int(Date().timeIntervalSince1970)).m4a"
        let idToTry = resolvedConvId > 0 ? "\(resolvedConvId)" : (Int(resolvedUuid) != nil ? resolvedUuid : "")
        var sent = false
        if !idToTry.isEmpty {
            if let _ = try? await StaffAPIClient.shared.uploadMultipart(
                "v1/chat/conversations/\(idToTry)/messages",
                fields: fields,
                fileField: "attachments[]",
                fileName: fileName,
                mimeType: "audio/m4a",
                fileData: data
            ) {
                sent = true
            }
        }
        if !sent && !resolvedUuid.isEmpty {
            _ = try? await StaffAPIClient.shared.uploadMultipart(
                "messenger/conversations/\(resolvedUuid)/messages",
                fields: fields,
                fileField: "file",
                fileName: fileName,
                mimeType: "audio/m4a",
                fileData: data
            )
        }
        await loadMessages(showSpinner: false, deltaOnly: false)
    }

    private func markAsRead() async {
        var body: [String: Any] = [:]
        if resolvedConvId > 0 { body["conversation_id"] = resolvedConvId }
        if !resolvedUuid.isEmpty { body["conversation_uuid"] = resolvedUuid }
        if (try? await StaffAPIClient.shared.post("messenger/read", body: body)) == nil, !resolvedUuid.isEmpty {
            _ = try? await StaffAPIClient.shared.post("messenger/conversations/\(resolvedUuid)/read")
        }
    }

    private func reactToMessage(_ m: StaffChatMessageItem, emoji: String) async {
        if let idx = messages.firstIndex(where: { $0.id == m.id }) {
            if !messages[idx].reactions.contains(emoji) {
                messages[idx].reactions.append(emoji)
            }
        }
        _ = try? await StaffAPIClient.shared.post("messenger/messages/\(m.uuidOrId)/react", body: ["emoji": emoji, "reaction": emoji])
    }

    private func toggleStarMessage(_ m: StaffChatMessageItem) async {
        if let idx = messages.firstIndex(where: { $0.id == m.id }) {
            messages[idx].isStarred.toggle()
        }
        let convKeyStr = !resolvedUuid.isEmpty ? resolvedUuid : "\(resolvedConvId)"
        _ = try? await StaffAPIClient.shared.post("messenger/conversations/\(convKeyStr)/messages/\(m.uuidOrId)/star")
    }

    private func deleteMessageForMe(_ m: StaffChatMessageItem) async {
        deletedForMeIds.insert(m.uuidOrId)
        deletedForMeIds.insert("\(m.id)")
        UserDefaults.standard.set(Array(deletedForMeIds), forKey: "deleted_for_me_msg_ids")
        _ = try? await StaffAPIClient.shared.post("messenger/messages/\(m.uuidOrId)/delete-for-me")
    }

    private func deleteMessageForEveryone(_ m: StaffChatMessageItem) async {
        if let idx = messages.firstIndex(where: { $0.id == m.id }) {
            messages[idx].isDeleted = true
            messages[idx].body = "🚫 This message was deleted"
        }
        let key = m.uuidOrId
        _ = try? await StaffAPIClient.shared.delete("v1/chat/messages/\(key)")
        _ = try? await StaffAPIClient.shared.delete("messenger/messages/\(key)")
    }

    private var threadConvKey: String {
        let cid = resolvedConvId > 0 ? resolvedConvId : conversationId
        let u = !resolvedUuid.isEmpty ? resolvedUuid : conversationUuid
        return cid > 0 ? "conv_\(cid)" : "uuid_\(u)"
    }

    private var isThreadPeerBlocked: Bool {
        let cid = resolvedConvId > 0 ? resolvedConvId : conversationId
        let u = !resolvedUuid.isEmpty ? resolvedUuid : conversationUuid
        return StaffModerationStore.isConversationBlocked(
            id: threadConvKey,
            uuid: u,
            convId: cid,
            peerUserId: peerUserId
        )
    }

    private func reportThreadPeer(reason: String) {
        let targetId = !resolvedUuid.isEmpty ? resolvedUuid : "\(resolvedConvId > 0 ? resolvedConvId : conversationId)"
        callStatusBanner = "Report submitted (\(reason)). Thank you for keeping Lipslay safe."
        Task {
            await StaffModerationStore.reportContent(
                targetType: "chat_user",
                targetId: targetId,
                reportedUserId: peerUserId,
                reason: reason
            )
        }
    }

    private func toggleBlockThreadPeer() {
        let cid = resolvedConvId > 0 ? resolvedConvId : conversationId
        let u = !resolvedUuid.isEmpty ? resolvedUuid : conversationUuid
        let newBlocked = !isThreadPeerBlocked
        StaffModerationStore.setBlocked(
            blocked: newBlocked,
            userId: peerUserId,
            convKey: threadConvKey,
            uuid: u,
            convId: cid
        )
        if peerUserId > 0 {
            Task {
                await StaffModerationStore.syncBlockServer(userId: peerUserId, blocked: newBlocked, reason: "blocked_from_chat_thread")
            }
        }
        if newBlocked {
            dismiss()
        } else {
            callStatusBanner = "User unblocked."
        }
    }

    private func startCall(type: String) async {
        await StaffVoipCallManager.shared.startOutgoingCall(
            calleeId: peerUserId,
            conversationId: resolvedConvId > 0 ? resolvedConvId : conversationId,
            conversationUuid: !resolvedUuid.isEmpty ? resolvedUuid : conversationUuid,
            peerName: lockedPeerTitle.isEmpty ? peerTitle : lockedPeerTitle,
            peerAvatar: peerAvatar,
            isVideo: type == "video"
        )
    }
}

// MARK: - Contacts & New Chat Sheet (Local-First CNContactStore + False Default on is_registered + Referral Invite Link)

struct StaffNewChatContactSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onSelectConversation: (StaffChatConversationItem) -> Void
    @State private var contacts: [[String: Any]] = []
    @State private var selectedTab = "All"
    @State private var searchText = ""
    @State private var isLoading = true
    @State private var isOpening = false
    @State private var isSyncingPhonebook = false
    @State private var showAddContactSheet = false
    @State private var showContactsDisclosureSheet = false
    @State private var showContactsPrivacySheet = false
    @State private var showContactsSettingsAlert = false
    @ObservedObject private var contactObserver = StaffContactAutoObserver.shared

    private var inviteShareText: String {
        let ref = StaffSessionStore.shared.activeReferralCode
        let urlPart = ref.isEmpty ? "https://lipslay.ae" : "https://lipslay.ae/?ref=\(ref)"
        let codeNote = ref.isEmpty ? "" : " Use my VIP code \(ref)!"
        return "Join me on Lipslay — UAE's #1 Salon, Beauty & Spa Super-App!\(codeNote) Book & chat with verified specialists: \(urlPart)"
    }

    private var deduplicatedContacts: [[String: Any]] {
        var map: [String: [String: Any]] = [:]
        var noPhoneList: [[String: Any]] = []
        for item in contacts {
            let rawPhone = item.string("phone", fallback: item.string("mobile")).filter { $0.isNumber }
            let key = rawPhone.count >= 9 ? String(rawPhone.suffix(9)) : rawPhone
            if key.isEmpty {
                noPhoneList.append(item)
                continue
            }
            let isOnLipslay = (item.int("id") > 0 || item.int("user_id") > 0 || item.bool("is_registered", fallback: false))
            if let existing = map[key] {
                let existingRegistered = (existing.int("id") > 0 || existing.int("user_id") > 0 || existing.bool("is_registered", fallback: false))
                if isOnLipslay && !existingRegistered {
                    map[key] = item
                }
            } else {
                map[key] = item
            }
        }
        return Array(map.values) + noPhoneList
    }

    private var friendsContacts: [[String: Any]] {
        deduplicatedContacts.filter { $0.int("id") > 0 || $0.int("user_id") > 0 || $0.bool("is_registered", fallback: false) }
    }

    private var inviteContacts: [[String: Any]] {
        deduplicatedContacts.filter { $0.int("id") == 0 && $0.int("user_id") == 0 && !$0.bool("is_registered", fallback: false) }
    }

    private var activeList: [[String: Any]] {
        let base: [[String: Any]]
        switch selectedTab {
        case "Friends": base = friendsContacts
        case "Invite": base = inviteContacts
        default: base = deduplicatedContacts
        }
        if searchText.isEmpty { return base }
        return base.filter {
            $0.string("name").localizedCaseInsensitiveContains(searchText) ||
            $0.string("phone").localizedCaseInsensitiveContains(searchText) ||
            $0.string("role").localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(StaffTheme.textMuted)
                        TextField("Search name or mobile number...", text: $searchText)
                            .foregroundStyle(StaffTheme.ink)
                    }
                    .padding(10)
                    .background(StaffTheme.surface)
                    .clipShape(Capsule())

                    Button {
                        showAddContactSheet = true
                    } label: {
                        Label("Add", systemImage: "person.badge.plus")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(StaffTheme.rose)
                            .clipShape(Capsule())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        quickInviteButton(title: "WhatsApp", icon: "message.fill", color: Color(hex: 0x25D366)) {
                            let encoded = inviteShareText.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                            if let url = URL(string: "https://wa.me/?text=\(encoded)") {
                                UIApplication.shared.open(url)
                            }
                        }
                        quickInviteButton(title: "Telegram", icon: "paperplane.fill", color: Color(hex: 0x0088CC)) {
                            let encoded = inviteShareText.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                            if let url = URL(string: "https://t.me/share/url?url=https://lipslay.ae&text=\(encoded)") {
                                UIApplication.shared.open(url)
                            }
                        }
                        quickInviteButton(title: "SMS Invite", icon: "bubble.left.fill", color: StaffTheme.emerald) {
                            let encoded = inviteShareText.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                            if let url = URL(string: "sms:?body=\(encoded)") {
                                UIApplication.shared.open(url)
                            }
                        }
                        ShareLink(item: inviteShareText) {
                            HStack(spacing: 5) {
                                Image(systemName: "square.and.arrow.up")
                                Text("Share Link")
                            }
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(StaffTheme.gold)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(StaffTheme.surface)
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(StaffTheme.gold.opacity(0.4), lineWidth: 1))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }

                HStack(spacing: 8) {
                    contactTabPill(id: "All", label: "All Contacts (\(deduplicatedContacts.count))")
                    contactTabPill(id: "Friends", label: "Friends (\(friendsContacts.count))")
                    contactTabPill(id: "Invite", label: "Invite (\(inviteContacts.count))")
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)

                if isLoading && activeList.isEmpty {
                    Spacer()
                    ProgressView().tint(StaffTheme.rose)
                    Spacer()
                } else if activeList.isEmpty {
                    Spacer()
                    VStack(spacing: 10) {
                        Image(systemName: "person.2.crop.square.stack")
                            .font(.system(size: 38))
                            .foregroundStyle(StaffTheme.textMuted)
                        Text("No contacts in this tab")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        if StaffContactSyncService.isPermissionDeniedOrRestricted {
                            Text("Contacts access is turned off in iOS Settings.")
                                .font(.caption)
                                .foregroundStyle(StaffTheme.textMuted)
                            Button {
                                StaffContactAutoObserver.openAppSettings()
                            } label: {
                                Label("Open iOS Settings", systemImage: "gear")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(StaffTheme.rose)
                                    .clipShape(Capsule())
                            }
                        }
                        Button {
                            showAddContactSheet = true
                        } label: {
                            Text("+ Add Contact by Phone")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(StaffTheme.gold)
                        }
                    }
                    Spacer()
                } else {
                    List {
                        ForEach(Array(activeList.enumerated()), id: \.offset) { _, person in
                            let uid = person.int("id") > 0 ? person.int("id") : person.int("user_id")
                            let name = person.string("name", fallback: "Contact")
                            let isFriend = uid > 0 || person.bool("is_registered", fallback: false)
                            let role = person.string("role", fallback: person.string("designation", fallback: isFriend ? "Lipslay Member" : "Phone Contact"))
                            let rawPhone = person.string("phone", fallback: person.string("mobile"))
                            let displayPhone = isFriend ? StaffPhoneMasker.mask(rawPhone) : rawPhone
                            let avatar = person.string("avatar", fallback: person.string("image"))

                            HStack(spacing: 12) {
                                StaffAvatarView(url: avatar, name: name, size: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(name)
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(StaffTheme.ink)
                                    Text(displayPhone.isEmpty ? role.capitalized : "\(role.capitalized) • \(displayPhone)")
                                        .font(.caption2)
                                        .foregroundStyle(StaffTheme.textMuted)
                                }
                                Spacer()

                                if isFriend {
                                    Button {
                                        Task {
                                            await StaffVoipCallManager.shared.startOutgoingCall(
                                                calleeId: uid,
                                                peerName: name,
                                                peerAvatar: avatar,
                                                isVideo: false
                                            )
                                        }
                                    } label: {
                                        Image(systemName: "phone.fill")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.white)
                                            .frame(width: 32, height: 32)
                                            .background(StaffTheme.emerald)
                                            .clipShape(Circle())
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        guard !isOpening else { return }
                                        isOpening = true
                                        Task {
                                            let conv = await StaffChatResolution.resolveUserConversation(
                                                userId: uid,
                                                fallbackTitle: name,
                                                fallbackPhone: rawPhone,
                                                role: role
                                            )
                                            isOpening = false
                                            dismiss()
                                            onSelectConversation(conv)
                                        }
                                    } label: {
                                        Text("Chat")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(StaffTheme.rose)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    Button {
                                        let encoded = inviteShareText.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                                        let cleanPhone = rawPhone.filter { $0.isNumber || $0 == "+" }
                                        if let url = URL(string: "sms:\(cleanPhone)?body=\(encoded)") {
                                            UIApplication.shared.open(url)
                                        }
                                    } label: {
                                        Text("Invite")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.black)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(StaffTheme.gold)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 4)
                            .listRowBackground(StaffTheme.surface)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationTitle("Contacts & New Chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    let isPermitted = StaffContactAutoObserver.isContactsPermissionGranted && contactObserver.contactsPrivacyEnabled
                    let status = CNContactStore.authorizationStatus(for: .contacts)
                    Button {
                        if status == .notDetermined && !StaffContactSyncService.hasAffirmativeConsent {
                            showContactsDisclosureSheet = true
                        } else if StaffContactSyncService.isPermissionDeniedOrRestricted {
                            showContactsSettingsAlert = true
                        } else {
                            showContactsPrivacySheet = true
                        }
                    } label: {
                        HStack(spacing: 5) {
                            if isSyncingPhonebook {
                                ProgressView()
                                    .scaleEffect(0.7)
                                    .tint(StaffTheme.gold)
                                Text("Finding people you know...")
                            } else if isPermitted {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(StaffTheme.emerald)
                                Text("Connected")
                            } else if status == .notDetermined {
                                Image(systemName: "person.crop.circle.badge.plus")
                                Text("Continue & Allow Contacts")
                            } else if StaffContactSyncService.isPermissionDeniedOrRestricted {
                                Image(systemName: "gear")
                                Text("Open iOS Settings")
                            } else {
                                Image(systemName: "hand.raised.fill")
                                Text("Contacts & Privacy")
                            }
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(isPermitted ? StaffTheme.emerald : StaffTheme.gold)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
            .sheet(isPresented: $showContactsDisclosureSheet) {
                StaffContactsDisclosureSheet(
                    onAllow: {
                        showContactsDisclosureSheet = false
                        Task {
                            let granted = await StaffContactSyncService.requestAccessAfterConsent()
                            if granted {
                                await loadContactsAndSync()
                            } else if StaffContactSyncService.isPermissionDeniedOrRestricted {
                                showContactsSettingsAlert = true
                            }
                        }
                    },
                    onSkip: {
                        StaffContactSyncService.snoozeDisclosure72h()
                        showContactsDisclosureSheet = false
                    }
                )
            }
            .sheet(isPresented: $showContactsPrivacySheet) {
                StaffContactsPrivacySettingsSheet()
            }
            .alert("Contacts Access Required", isPresented: $showContactsSettingsAlert) {
                Button("Open iOS Settings") {
                    StaffContactAutoObserver.openAppSettings()
                }
                Button("Not Now", role: .cancel) {}
            } message: {
                Text("Contacts permission is turned off in iOS Settings. Open iOS Settings to enable Contacts access for Lipslay Staff.")
            }
            .sheet(isPresented: $showAddContactSheet) {
                StaffAddContactSheet { conv in
                    showAddContactSheet = false
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 280_000_000)
                        dismiss()
                        onSelectConversation(conv)
                    }
                }
            }
            .task {
                let status = CNContactStore.authorizationStatus(for: .contacts)
                if status == .notDetermined
                    && !StaffContactSyncService.hasAffirmativeConsent
                    && !StaffContactSyncService.isDisclosureSnoozed
                {
                    showContactsDisclosureSheet = true
                }
                await loadContactsAndSync()
            }
        }
    }

    private func quickInviteButton(title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                Text(title)
            }
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(color.opacity(0.85))
            .clipShape(Capsule())
        }
    }

    private func contactTabPill(id: String, label: String) -> some View {
        let active = selectedTab == id
        return Button {
            selectedTab = id
        } label: {
            Text(label)
                .font(.caption2.weight(.bold))
                .foregroundStyle(active ? .white : StaffTheme.textMuted)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(active ? StaffTheme.rose : StaffTheme.surface)
                .clipShape(Capsule())
        }
    }

    private func loadContactsAndSync() async {
        isLoading = true
        // 1. Immediately display local phone contacts before network finishes
        let localDevice = await StaffContactSyncService.loadLocalDeviceContactsIfPermitted()
        if !localDevice.isEmpty {
            contacts = localDevice
            isLoading = false
        }

        // 2. Load server contacts
        if let res = try? await StaffAPIClient.shared.get("v1/chat/contacts") {
            let serverList = res.dictArray("data").isEmpty ? res.dictArray("contacts") : res.dictArray("data")
            if !serverList.isEmpty {
                contacts.append(contentsOf: serverList)
            }
        } else if let res = try? await StaffAPIClient.shared.get("messenger/contacts") {
            let serverList = res.dictArray("contacts").isEmpty ? res.dictArray("data") : res.dictArray("contacts")
            if !serverList.isEmpty {
                contacts.append(contentsOf: serverList)
            }
        }
        isLoading = false
        await syncPhonebook()
    }

    private func syncPhonebook() async {
        isSyncingPhonebook = true
        let synced = await StaffContactSyncService.syncDeviceContactsIfPermitted()
        if !synced.isEmpty {
            contacts.append(contentsOf: synced)
        }
        isSyncingPhonebook = false
    }
}

struct StaffContactsDisclosureSheet: View {
    let onAllow: () -> Void
    let onSkip: () -> Void
    @State private var showPrivacySettings = false

    private let bullets = [
        "Recognize returning clients instantly in Messenger",
        "1-tap call & chat with clients and salon team",
        "Share your booking profile easily"
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Spacer()
                ZStack {
                    Circle()
                        .fill(StaffTheme.rose.opacity(0.16))
                        .frame(width: 72, height: 72)
                    Image(systemName: "person.crop.circle.badge.plus")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(StaffTheme.rose)
                }

                Text("Connect Clients & Team")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(StaffTheme.ink)
                    .multilineTextAlignment(.center)

                Text("To easily message and call your clients and agency teammates on Lipslay, allow access to your contacts.")
                    .font(.subheadline)
                    .foregroundStyle(StaffTheme.textMuted)
                    .multilineTextAlignment(.center)

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(bullets, id: \.self) { bullet in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(StaffTheme.emerald)
                            Text(bullet)
                                .font(.caption)
                                .foregroundStyle(StaffTheme.ink)
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                Text("With your permission, Lipslay securely encrypts and uploads contact names and phone numbers over HTTPS to lipslay.ae to match people you know, enable in-app messaging/calling, and power referral invites you choose to send. Contacts are never sold or shown publicly, and you can turn off Contacts access or delete saved contacts anytime in Privacy Settings.")
                    .font(.caption2)
                    .foregroundStyle(StaffTheme.textMuted)
                    .multilineTextAlignment(.center)

                Button {
                    onAllow()
                } label: {
                    Text("Continue & Allow Contacts")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(StaffTheme.rose)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)

                HStack(spacing: 18) {
                    Button("Not Now") {
                        onSkip()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(StaffTheme.textMuted)

                    Button("Contacts & Privacy") {
                        showPrivacySettings = true
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(StaffTheme.gold)
                }

                Spacer()
            }
            .padding(24)
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showPrivacySettings) {
                StaffContactsPrivacySettingsSheet()
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - + Add Contact Sheet

struct StaffAddContactSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onSavedAndOpenChat: (StaffChatConversationItem) -> Void

    @State private var fullName = ""
    @State private var countryCode = "+971"
    @State private var phoneDigits = ""
    @State private var matchedUser: [String: Any]?
    @State private var isChecking = false
    @State private var isSaving = false

    private let countryCodes = ["+971", "+966", "+92", "+91", "+44", "+1"]

    var body: some View {
        NavigationStack {
            Form {
                Section("Contact Details") {
                    TextField("Full Name", text: $fullName)
                    HStack {
                        Picker("Country", selection: $countryCode) {
                            ForEach(countryCodes, id: \.self) { code in
                                Text(code).tag(code)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 85)

                        TextField("Mobile Number (e.g. 501234567)", text: $phoneDigits)
                            .keyboardType(.phonePad)
                            .onChange(of: phoneDigits) { _, val in
                                if val.count >= 7 {
                                    Task { await checkLipslayDirectory() }
                                }
                            }
                    }
                }

                if let match = matchedUser, (match.int("id") > 0 || match.int("user_id") > 0 || match.bool("is_registered", fallback: false)) {
                    Section("Lipslay Directory Match") {
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark.seal.fill").foregroundStyle(StaffTheme.emerald)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(match.string("name", fallback: fullName))
                                    .font(.subheadline.weight(.bold))
                                Text("Registered on Lipslay • Ready for Instant Chat")
                                    .font(.caption2)
                                    .foregroundStyle(StaffTheme.emerald)
                            }
                        }
                    }
                }

                Section {
                    Button {
                        Task { await saveAndStartChat() }
                    } label: {
                        HStack {
                            Spacer()
                            Text(isSaving ? "Opening Chat..." : "Save & Start Chat")
                                .fontWeight(.bold)
                            Spacer()
                        }
                    }
                    .disabled(phoneDigits.trimmingCharacters(in: .whitespaces).count < 6 || isSaving)
                }
            }
            .navigationTitle("Add New Contact")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func checkLipslayDirectory() async {
        isChecking = true
        defer { isChecking = false }
        let fullPhone = "\(countryCode)\(phoneDigits.filter { $0.isNumber })"
        if let res = try? await StaffAPIClient.shared.post("v1/messenger/contacts/sync", body: [
            "app_type": "staff",
            "app_source": "staff_app",
            "contacts": [["name": fullName.isEmpty ? fullPhone : fullName, "phone": fullPhone]]
        ]) {
            let matches = res.dictArray("matches").isEmpty ? res.dictArray("data") : res.dictArray("matches")
            matchedUser = matches.first
        }
    }

    private func saveAndStartChat() async {
        isSaving = true
        defer { isSaving = false }
        let fullPhone = "\(countryCode)\(phoneDigits.filter { $0.isNumber })"
        let resolvedName = fullName.isEmpty ? (matchedUser?.string("name", fallback: fullPhone) ?? fullPhone) : fullName
        let uid = matchedUser?.int("id") ?? matchedUser?.int("user_id") ?? 0

        let conv = await StaffChatResolution.resolveUserConversation(
            userId: uid,
            fallbackTitle: resolvedName,
            fallbackPhone: fullPhone,
            role: matchedUser?.string("role", fallback: "customer") ?? "customer"
        )
        dismiss()
        try? await Task.sleep(nanoseconds: 250_000_000)
        onSavedAndOpenChat(conv)
    }
}

// MARK: - New Group & 4-Plan 50%-OFF Broadcast Studio Sheet

struct StaffNewGroupSheet: View {
    @Environment(\.dismiss) private var dismiss
    var isBroadcast: Bool = false
    let onGroupCreated: (StaffChatConversationItem) -> Void
    @State private var groupName = ""
    @State private var contacts: [[String: Any]] = []
    @State private var selectedUserIds: Set<Int> = []
    @State private var rangeFromText = "1"
    @State private var rangeToText = "50"
    @State private var selectedPaidTier = ""
    @State private var checkoutTier: (id: String, name: String, amountAED: Double)?
    @State private var customRechargeAmount = "100"
    @State private var walletToast = ""
    @State private var showWalletCheckoutSheet = false
    @State private var isSaving = false

    // 4 Canonical 50%-OFF Broadcast Plans (1:1 parity with Android GrowScreen & Broadcast Studio)
    private let broadcastTiers: [(id: String, name: String, reach: String, orig: String, price: String, amountAED: Double)] = [
        ("starter_250", "Starter Blast (250 Clients)", "Targeted Local Clients", "AED 38", "AED 19", 19.0),
        ("growth_1000", "Growth Blast (1,000 Clients)", "District-Wide Promo", "AED 98", "AED 49", 49.0),
        ("vip_3000", "VIP Monthly (3,000 Clients)", "Monthly Retargeting", "AED 198", "AED 99/mo", 99.0),
        ("global_10000", "Global Mega (10,000 Clients)", "All 7 UAE Emirates", "AED 398", "AED 199/mo", 199.0)
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                TextField(isBroadcast ? "Broadcast List Name (e.g. VIP Clients)" : "Group Name (e.g. Dubai Marina Dispatch)", text: $groupName)
                    .padding(12)
                    .background(StaffTheme.surface)
                    .foregroundStyle(StaffTheme.ink)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 16)
                    .padding(.top, 12)

                if isBroadcast && false /* appleIapSdkEnabled == false (Guideline 3.1.1) */ {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("📢 50% OFF Broadcast & Promotion Studio")
                                .font(.caption.weight(.heavy))
                                .foregroundStyle(StaffTheme.gold)
                            Spacer()
                            Text("50% OFF")
                                .font(.system(size: 9, weight: .black))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(StaffTheme.rose)
                                .clipShape(Capsule())
                        }
                        ForEach(broadcastTiers, id: \.id) { tier in
                            let active = selectedPaidTier == tier.id
                            HStack {
                                Button {
                                    selectedPaidTier = active ? "" : tier.id
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(tier.name).font(.caption.weight(.bold)).foregroundStyle(StaffTheme.ink)
                                            Text(tier.reach).font(.caption2).foregroundStyle(StaffTheme.textMuted)
                                        }
                                        Spacer()
                                        Text(tier.orig).font(.caption2).strikethrough().foregroundStyle(StaffTheme.textMuted)
                                        Text(tier.price).font(.caption.weight(.black)).foregroundStyle(StaffTheme.gold)
                                    }
                                }
                                .buttonStyle(.plain)

                                Button {
                                    checkoutTier = (tier.id, tier.name, tier.amountAED)
                                } label: {
                                    Text("Unlock")
                                        .font(.system(size: 10, weight: .heavy))
                                        .foregroundStyle(.black)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(StaffTheme.gold)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(8)
                            .background(active ? StaffTheme.rose.opacity(0.22) : StaffTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        HStack(spacing: 8) {
                            TextField("Custom AED (10 - 50,000)", text: $customRechargeAmount)
                                .keyboardType(.numberPad)
                                .font(.caption)
                                .padding(8)
                                .background(StaffTheme.surfaceElevated)
                                .foregroundStyle(StaffTheme.ink)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            Button {
                                showWalletCheckoutSheet = true
                            } label: {
                                Text("Top Up Wallet")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(StaffTheme.gold)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                        }
                        if !walletToast.isEmpty {
                            Text(walletToast).font(.caption2.weight(.bold)).foregroundStyle(StaffTheme.emerald)
                        }
                    }
                    .padding(12)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 16)
                }

                HStack(spacing: 8) {
                    Text("From").font(.caption2).foregroundStyle(StaffTheme.textMuted)
                    TextField("1", text: $rangeFromText)
                        .keyboardType(.numberPad)
                        .font(.caption.weight(.bold))
                        .frame(width: 42)
                        .padding(6)
                        .background(StaffTheme.surface)
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    Text("To").font(.caption2).foregroundStyle(StaffTheme.textMuted)
                    TextField("50", text: $rangeToText)
                        .keyboardType(.numberPad)
                        .font(.caption.weight(.bold))
                        .frame(width: 48)
                        .padding(6)
                        .background(StaffTheme.surface)
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    Button {
                        let start = max(1, Int(rangeFromText) ?? 1)
                        let end = max(start, Int(rangeToText) ?? contacts.count)
                        for idx in contacts.indices {
                            let oneBased = idx + 1
                            if oneBased >= start && oneBased <= end {
                                let uid = contacts[idx].int("id") > 0 ? contacts[idx].int("id") : contacts[idx].int("user_id")
                                if uid > 0 { selectedUserIds.insert(uid) }
                            }
                        }
                    } label: {
                        Text("🔢 Select Range")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(StaffTheme.gold)
                            .clipShape(Capsule())
                    }
                    Spacer()
                    Button(selectedUserIds.count == contacts.count ? "Clear" : "All") {
                        if selectedUserIds.count == contacts.count {
                            selectedUserIds.removeAll()
                        } else {
                            for person in contacts {
                                let uid = person.int("id") > 0 ? person.int("id") : person.int("user_id")
                                if uid > 0 { selectedUserIds.insert(uid) }
                            }
                        }
                    }
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(StaffTheme.rose)
                }
                .padding(.horizontal, 16)

                List {
                    ForEach(Array(contacts.enumerated()), id: \.offset) { idx, person in
                        let uid = person.int("id") > 0 ? person.int("id") : person.int("user_id")
                        let name = person.string("name", fallback: "Member")
                        let selected = selectedUserIds.contains(uid)
                        Button {
                            if selected { selectedUserIds.remove(uid) } else { selectedUserIds.insert(uid) }
                        } label: {
                            HStack {
                                Text("#\(idx + 1)")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(StaffTheme.textMuted)
                                    .frame(width: 28, alignment: .leading)
                                StaffAvatarView(url: person.string("avatar"), name: name, size: 38)
                                Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(StaffTheme.ink)
                                Spacer()
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected ? StaffTheme.rose : StaffTheme.textMuted)
                            }
                        }
                        .listRowBackground(StaffTheme.surface)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)

                Button {
                    Task { await createGroup() }
                } label: {
                    Text(isSaving ? "Creating..." : "Create \(isBroadcast ? "Broadcast" : "Group") (\(selectedUserIds.count))")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(groupName.isEmpty ? StaffTheme.textMuted : .white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(groupName.isEmpty ? StaffTheme.surfaceElevated : StaffTheme.rose)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .disabled(groupName.isEmpty || isSaving)
                .padding(16)
            }
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationTitle(isBroadcast ? "New Broadcast" : "New Team Group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
            .sheet(isPresented: $showWalletCheckoutSheet) {
                let amt = Double(max(10, min(50000, Int(customRechargeAmount) ?? 100)))
                StaffUniversalCheckoutSheet(
                    title: "Broadcast Wallet Top-Up",
                    subtitle: "Instant AED recharge via 3DS Encrypted Stripe Card",
                    amountAED: amt,
                    purpose: .walletTopUp,
                    allowWalletPayment: false
                ) { _ in
                    walletToast = "Wallet topped up with AED \(Int(amt))!"
                }
            }
            .sheet(
                isPresented: Binding(
                    get: { checkoutTier != nil },
                    set: { if !$0 { checkoutTier = nil } }
                )
            ) {
                if let tier = checkoutTier {
                    StaffUniversalCheckoutSheet(
                        title: tier.name,
                        subtitle: "50% OFF Broadcast Promotion Plan • 3DS Encrypted Card or Wallet",
                        amountAED: tier.amountAED,
                        purpose: .growAction(
                            endpoint: "/staff/grow/broadcast-package",
                            payload: [
                                "plan_id": tier.id,
                                "package": tier.id,
                                "name": tier.name,
                                "amount": tier.amountAED
                            ]
                        ),
                        allowWalletPayment: true
                    ) { _ in
                        selectedPaidTier = tier.id
                        walletToast = "Activated \(tier.name)!"
                        checkoutTier = nil
                    }
                }
            }
            .task {
                if let res = try? await StaffAPIClient.shared.get("v1/chat/contacts") {
                    contacts = res.dictArray("data").isEmpty ? res.dictArray("contacts") : res.dictArray("data")
                }
            }
        }
    }

    private func createGroup() async {
        isSaving = true
        defer { isSaving = false }
        let endpoint = isBroadcast ? "messenger/broadcasts" : "messenger/groups"
        let selectedIdsArray = Array(selectedUserIds)
        var payload: [String: Any] = [
            "name": groupName,
            "is_broadcast": isBroadcast,
            "member_ids": selectedIdsArray,
            "recipient_ids": selectedIdsArray,
            "paid_tier": selectedPaidTier
        ]
        if selectedPaidTier.isEmpty && !isBroadcast {
            payload.removeValue(forKey: "paid_tier")
        }
        if let res = try? await StaffAPIClient.shared.post(endpoint, body: payload) {
            let d = res.dict("conversation") ?? res.dict("data") ?? res
            let item = StaffChatConversationItem.parse(d)
            dismiss()
            onGroupCreated(item)
        }
    }
}

// MARK: - Call History Sheet

struct StaffCallHistorySheet: View {
    @Environment(StaffAuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var calls: [[String: Any]] = []
    @State private var isLoading = true

    private var filteredCalls: [[String: Any]] {
        let myId = auth.user?.id ?? 0
        let myName = (auth.user?.name ?? "").lowercased()
        let junkPatterns = ["test", "audit", "demo", "probe", "dummy", "verify", "fake", "bot", "seed", "sample", "qa"]
        return calls.filter { c in
            let callerId = c.int("caller_id")
            let calleeId = c.int("callee_id")
            if myId > 0 && callerId == myId && calleeId == myId { return false }
            let rawPeer = c.string("peer_name", fallback: c.string("callee_name", fallback: c.string("caller_name", fallback: c.string("title", fallback: "Lipslay Call"))))
            let lower = rawPeer.lowercased()
            if !myName.isEmpty && lower == myName { return false }
            if junkPatterns.contains(where: { lower.contains($0) }) { return false }
            return true
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView().tint(StaffTheme.rose)
                } else if filteredCalls.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "phone.arrow.up.right")
                            .font(.system(size: 40))
                            .foregroundStyle(StaffTheme.textMuted)
                        Text("No recent calls")
                            .font(.headline)
                            .foregroundStyle(StaffTheme.ink)
                    }
                } else {
                    List {
                        ForEach(Array(filteredCalls.enumerated()), id: \.offset) { _, c in
                            let rawName = c.string("peer_name", fallback: c.string("callee_name", fallback: c.string("caller_name", fallback: c.string("title", fallback: "Lipslay Call"))))
                            let cleanName = rawName.lowercased() == "google" ? "Lipslay Reception" : rawName
                            let peerId = c.int("peer_id") > 0 ? c.int("peer_id") : (c.int("caller_id") == (auth.user?.id ?? 0) ? c.int("callee_id") : c.int("caller_id"))
                            let isVid = c.string("type") == "video"
                            HStack(spacing: 12) {
                                Image(systemName: isVid ? "video.fill" : "phone.fill")
                                    .foregroundStyle(StaffTheme.emerald)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(cleanName)
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(StaffTheme.ink)
                                    Text("\(c.string("status", fallback: "Completed").capitalized) • \(c.string("created_at_human", fallback: c.string("created_at")))")
                                        .font(.caption)
                                        .foregroundStyle(StaffTheme.textMuted)
                                }
                                Spacer()
                                if peerId > 0 {
                                    Button {
                                        dismiss()
                                        Task {
                                            await StaffVoipCallManager.shared.startOutgoingCall(
                                                calleeId: peerId,
                                                peerName: cleanName,
                                                isVideo: isVid
                                            )
                                        }
                                    } label: {
                                        Image(systemName: isVid ? "video.fill" : "phone.fill")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.white)
                                            .frame(width: 32, height: 32)
                                            .background(StaffTheme.emerald)
                                            .clipShape(Circle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .listRowBackground(StaffTheme.surface)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationTitle("Call Logs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !filteredCalls.isEmpty {
                        Button("Clear", role: .destructive) {
                            Task {
                                _ = try? await StaffAPIClient.shared.delete("messenger/call-history")
                                calls = []
                            }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                isLoading = true
                if let res = try? await StaffAPIClient.shared.get("messenger/call-history") {
                    calls = res.dictArray("calls").isEmpty ? res.dictArray("data") : res.dictArray("calls")
                }
                isLoading = false
            }
        }
    }
}

// MARK: - Post 24h Status Sheet

struct StaffPostStatusSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onPosted: () -> Void
    @State private var caption = ""
    @State private var isPosting = false
    @State private var showCameraStudio = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var capturedMedia: StaffCapturedMedia?
    @State private var safetyError: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Text("Share a 24-hour photo, video, or text status with your clients & team")
                    .font(.subheadline)
                    .foregroundStyle(StaffTheme.textMuted)
                    .multilineTextAlignment(.center)

                if let err = safetyError {
                    Text(err)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(10)
                        .frame(maxWidth: .infinity)
                        .background(Color.red.opacity(0.85))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                HStack(spacing: 12) {
                    Button {
                        showCameraStudio = true
                    } label: {
                        Label("0.5x–3x Camera", systemImage: "camera.aperture")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(StaffTheme.rose)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }

                    PhotosPicker(selection: $selectedPhotoItem, matching: .any(of: [.images, .videos])) {
                        Label("Photo & Video", systemImage: "photo.on.rectangle.angled")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(StaffTheme.gold)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .onChange(of: selectedPhotoItem) { _, newItem in
                        guard let newItem else { return }
                        Task {
                            let isVid = newItem.supportedContentTypes.contains { $0.conforms(to: .movie) || $0.conforms(to: .video) }
                            if isVid, let rawData = try? await newItem.loadTransferable(type: Data.self) {
                                let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("story_raw_\(Int(Date().timeIntervalSince1970)).mov")
                                try? rawData.write(to: tmp, options: .atomic)
                                defer { try? FileManager.default.removeItem(at: tmp) }
                                if let out = try? await StaffVideoTranscoder.transcodeTo720pMP4(sourceURL: tmp) {
                                    capturedMedia = StaffCapturedMedia(
                                        data: out.data,
                                        mimeType: "video/mp4",
                                        fileName: out.mp4URL.lastPathComponent,
                                        isVideo: true,
                                        thumbnailData: out.thumbnailData
                                    )
                                }
                            } else if let data = try? await newItem.loadTransferable(type: Data.self) {
                                capturedMedia = StaffCapturedMedia(
                                    data: data,
                                    mimeType: "image/jpeg",
                                    fileName: "story_\(Int(Date().timeIntervalSince1970)).jpg",
                                    isVideo: false,
                                    thumbnailData: nil
                                )
                            }
                            selectedPhotoItem = nil
                        }
                    }
                }

                if let media = capturedMedia {
                    HStack(spacing: 12) {
                        if !media.isVideo, let uiImg = UIImage(data: media.data) {
                            Image(uiImage: uiImg)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 56, height: 56)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        } else {
                            Image(systemName: "video.fill")
                                .font(.title2)
                                .foregroundStyle(StaffTheme.gold)
                                .frame(width: 56, height: 56)
                                .background(StaffTheme.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(media.isVideo ? "720p MP4 Video Story Attached" : "Photo Story Attached")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(StaffTheme.ink)
                            Text("\(max(1, media.data.count / 1024)) KB ready to upload")
                                .font(.caption2)
                                .foregroundStyle(StaffTheme.emerald)
                        }
                        Spacer()
                        Button {
                            capturedMedia = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(StaffTheme.textMuted)
                        }
                    }
                    .padding(10)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                TextEditor(text: $caption)
                    .frame(height: 110)
                    .padding(10)
                    .scrollContentBackground(.hidden)
                    .background(StaffTheme.surface)
                    .foregroundStyle(StaffTheme.ink)
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                Button {
                    if let violation = StaffContentSafetyFilter.validatePublicText(caption) {
                        safetyError = violation
                        return
                    }
                    safetyError = nil
                    Task {
                        isPosting = true
                        var didPost = false
                        var postErrorMessage: String?

                        if let media = capturedMedia {
                            let fields: [String: String] = [
                                "type": media.isVideo ? "video" : "image",
                                "caption": caption,
                                "text": caption
                            ]
                            do {
                                _ = try await StaffAPIClient.shared.uploadMultipart(
                                    "stories",
                                    fields: fields,
                                    fileField: "file",
                                    fileName: media.fileName,
                                    mimeType: media.mimeType,
                                    fileData: media.data
                                )
                                didPost = true
                            } catch let err as StaffApiError where err.code == 404 || err.code == 405 {
                                do {
                                    _ = try await StaffAPIClient.shared.uploadMultipart(
                                        "messenger/status",
                                        fields: fields,
                                        fileField: "file",
                                        fileName: media.fileName,
                                        mimeType: media.mimeType,
                                        fileData: media.data
                                    )
                                    didPost = true
                                } catch {
                                    postErrorMessage = (error as? StaffApiError)?.message ?? "Could not post 24h status right now."
                                }
                            } catch {
                                postErrorMessage = (error as? StaffApiError)?.message ?? "Could not post 24h status right now."
                            }
                        } else {
                            let bodyPayload: [String: Any] = [
                                "type": "text",
                                "text": caption,
                                "caption": caption,
                                "bg_color": "#E11D48"
                            ]
                            do {
                                _ = try await StaffAPIClient.shared.post("messenger/status", body: bodyPayload)
                                didPost = true
                            } catch let err as StaffApiError where err.code == 404 || err.code == 405 {
                                do {
                                    _ = try await StaffAPIClient.shared.post("stories", body: bodyPayload)
                                    didPost = true
                                } catch {
                                    postErrorMessage = (error as? StaffApiError)?.message ?? "Could not post 24h status right now."
                                }
                            } catch {
                                postErrorMessage = (error as? StaffApiError)?.message ?? "Could not post 24h status right now."
                            }
                        }

                        isPosting = false
                        if didPost {
                            onPosted()
                            dismiss()
                        } else {
                            safetyError = postErrorMessage ?? "Could not post 24h status. Please try again."
                        }
                    }
                } label: {
                    Text(isPosting ? "Posting..." : "Post 24h Status")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle((caption.trimmingCharacters(in: .whitespaces).isEmpty && capturedMedia == nil) ? StaffTheme.textMuted : .white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background((caption.trimmingCharacters(in: .whitespaces).isEmpty && capturedMedia == nil) ? StaffTheme.surfaceElevated : StaffTheme.rose)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .disabled((caption.trimmingCharacters(in: .whitespaces).isEmpty && capturedMedia == nil) || isPosting)

                Spacer()
            }
            .padding(20)
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationTitle("My Status")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
            .fullScreenCover(isPresented: $showCameraStudio) {
                StaffCameraStudioSheet(title: "Story Camera Studio", mode: .photoAndVideo, allowViewOnceToggle: false) { media in
                    capturedMedia = media
                }
            }
        }
    }
}

// MARK: - Status Viewer Sheet (Zero Fake Fallback Caption)

struct StaffStatusViewerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let story: [String: Any]
    @State private var progress: CGFloat = 0.0
    @State private var isPaused = false
    @State private var storyVideoPlayer: AVPlayer?
    @State private var moderationBanner: String?

    private var storyAuthorId: Int {
        story.int("user_id") > 0 ? story.int("user_id") : (story.dict("user")?.int("id") ?? 0)
    }

    var body: some View {
        ZStack {
            Color(hex: 0x111827).ignoresSafeArea()

            VStack(spacing: 16) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.25)).frame(height: 3)
                        Capsule().fill(StaffTheme.gold).frame(width: geo.size.width * progress, height: 3)
                    }
                }
                .frame(height: 3)
                .padding(.horizontal, 16)
                .padding(.top, 12)

                HStack(spacing: 10) {
                    StaffAvatarView(
                        url: story.string("user_avatar", fallback: story.string("avatar")),
                        name: story.string("user_name", fallback: "Status"),
                        size: 38
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(story.string("user_name", fallback: "Lipslay Pro"))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                        Text(story.string("created_at_human", fallback: "24h Status"))
                            .font(.caption2)
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                    Spacer()

                    if storyAuthorId <= 0 || storyAuthorId != StaffSessionStore.shared.userId {
                        Menu {
                            Menu("Report Status") {
                                ForEach(["Spam", "Inappropriate Content", "Harassment or Abuse"], id: \.self) { reason in
                                    Button(reason) {
                                        moderationBanner = "Status reported (\(reason)). Thank you for keeping Lipslay safe."
                                        let sid = story.int("id")
                                        let uid = storyAuthorId
                                        Task {
                                            await StaffModerationStore.reportContent(
                                                targetType: "story",
                                                targetId: sid > 0 ? "\(sid)" : "\(uid)",
                                                reportedUserId: uid,
                                                reason: reason
                                            )
                                        }
                                    }
                                }
                            }
                            Button(role: .destructive) {
                                let uid = storyAuthorId
                                StaffModerationStore.setBlocked(blocked: true, userId: uid)
                                if uid > 0 {
                                    Task {
                                        await StaffModerationStore.syncBlockServer(userId: uid, blocked: true, reason: "blocked_from_status")
                                    }
                                }
                                dismiss()
                            } label: {
                                Label("Block User", systemImage: "hand.raised.fill")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.white.opacity(0.85))
                        }
                    }

                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
                .padding(.horizontal, 16)

                if let banner = moderationBanner {
                    Text(banner)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(StaffTheme.gold)
                        .clipShape(Capsule())
                }

                Spacer()

                let mediaUrl = story.string("media_url", fallback: story.string("video_url", fallback: story.string("image")))
                let resolvedStoryUrl = mediaUrl.isEmpty
                    ? ""
                    : (mediaUrl.hasPrefix("http") ? mediaUrl : "https://lipslay.ae/\(mediaUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/")))")
                if !resolvedStoryUrl.isEmpty, let url = URL(string: resolvedStoryUrl) {
                    if StaffChatMediaKindHelper.isVideo(resolvedStoryUrl, type: story.string("type")) {
                        VideoPlayer(player: storyVideoPlayer)
                            .frame(maxHeight: 420)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                            .padding(.horizontal, 12)
                            .onAppear {
                                let av = AVPlayer(url: url)
                                storyVideoPlayer = av
                                av.play()
                            }
                    } else {
                        AsyncImage(url: url) { phase in
                            if case .success(let img) = phase {
                                img.resizable().scaledToFit()
                            } else {
                                ProgressView().tint(StaffTheme.gold)
                            }
                        }
                        .frame(maxHeight: 420)
                    }
                }

                let caption = story.string("caption", fallback: story.string("text")).trimmingCharacters(in: .whitespacesAndNewlines)
                if !caption.isEmpty {
                    Text(caption)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }

                Spacer()

                Text(isPaused ? "Paused • Release to resume" : "Hold screen to pause")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(.bottom, 16)
            }
        }
        .preferredColorScheme(.dark)
        .onChange(of: isPaused) { _, paused in
            if paused {
                storyVideoPlayer?.pause()
            } else {
                storyVideoPlayer?.play()
            }
        }
        .onDisappear {
            storyVideoPlayer?.pause()
            storyVideoPlayer = nil
        }
        .onLongPressGesture(minimumDuration: 0.2, pressing: { pressing in
            isPaused = pressing
        }, perform: {})
        .task {
            while progress < 1.0 && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                if !isPaused {
                    progress += 0.02
                }
            }
            if progress >= 1.0 { dismiss() }
        }
    }
}

// MARK: - Full-Screen Media Lightbox Sheet (1x–5x Pinch-to-Zoom + Video Playback + Save to PHPhotoLibrary)

struct StaffMediaLightboxSheet: View {
    @Environment(\.dismiss) private var dismiss
    let url: String
    let title: String
    @State private var videoPlayer: AVPlayer?
    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0
    @State private var saveToast: String?
    @State private var isSavingToPhotos = false

    private var resolvedUrlString: String {
        url.hasPrefix("http") ? url : "https://lipslay.ae/\(url.trimmingCharacters(in: CharacterSet(charactersIn: "/")))"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let validUrl = URL(string: resolvedUrlString) {
                    if StaffChatMediaKindHelper.isVideo(resolvedUrlString) {
                        VideoPlayer(player: videoPlayer)
                            .ignoresSafeArea(edges: .bottom)
                            .onAppear {
                                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
                                try? AVAudioSession.sharedInstance().setActive(true)
                                let av = AVPlayer(url: validUrl)
                                videoPlayer = av
                                av.play()
                            }
                            .onDisappear {
                                videoPlayer?.pause()
                                videoPlayer = nil
                            }
                    } else {
                        AsyncImage(url: validUrl) { phase in
                            if case .success(let img) = phase {
                                img.resizable()
                                    .scaledToFit()
                                    .scaleEffect(zoomScale)
                                    .gesture(
                                        MagnifyGesture()
                                            .onChanged { value in
                                                let updated = lastZoomScale * value.magnification
                                                zoomScale = min(5.0, max(1.0, updated))
                                            }
                                            .onEnded { _ in
                                                lastZoomScale = zoomScale
                                            }
                                    )
                                    .onTapGesture(count: 2) {
                                        withAnimation(.spring(response: 0.25)) {
                                            if zoomScale > 1.05 {
                                                zoomScale = 1.0
                                                lastZoomScale = 1.0
                                            } else {
                                                zoomScale = 2.5
                                                lastZoomScale = 2.5
                                            }
                                        }
                                    }
                            } else {
                                ProgressView().tint(StaffTheme.gold)
                            }
                        }
                    }
                }

                if let toast = saveToast {
                    VStack {
                        Spacer()
                        Text(toast)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(StaffTheme.gold)
                            .clipShape(Capsule())
                            .padding(.bottom, 28)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !title.hasPrefix("View Once") {
                        Button {
                            Task { await saveMediaToPhotoLibrary() }
                        } label: {
                            if isSavingToPhotos {
                                ProgressView().tint(StaffTheme.gold)
                            } else {
                                Label("Save", systemImage: "square.and.arrow.down")
                                    .foregroundStyle(StaffTheme.gold)
                            }
                        }
                        .disabled(isSavingToPhotos)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func saveMediaToPhotoLibrary() async {
        guard let validUrl = URL(string: resolvedUrlString) else { return }
        isSavingToPhotos = true
        defer { isSavingToPhotos = false }

        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            saveToast = "Enable Photo Library permission in Settings to save media."
            return
        }

        do {
            let (data, _) = try await URLSession.shared.data(from: validUrl)
            if StaffChatMediaKindHelper.isVideo(resolvedUrlString) {
                let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
                    .appendingPathComponent("lipslay_save_\(Int(Date().timeIntervalSince1970)).mp4")
                try data.write(to: tmp, options: .atomic)
                defer { try? FileManager.default.removeItem(at: tmp) }
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: tmp)
                }
                saveToast = "Saved video to Photos!"
            } else if let img = UIImage(data: data) {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAsset(from: img)
                }
                saveToast = "Saved photo to Photos!"
            }
        } catch {
            saveToast = "Could not save media right now."
        }
    }
}

// MARK: - Forward Message Picker Sheet

struct StaffForwardMessagePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let messageText: String
    @State private var targets: [[String: Any]] = []
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(targets.enumerated()), id: \.offset) { _, t in
                    let cid = t.int("id")
                    let uuid = t.string("uuid", fallback: "\(cid)")
                    let title = t.string("title", fallback: t.string("name", fallback: "Chat"))
                    Button {
                        Task {
                            _ = try? await StaffAPIClient.shared.post("messenger/conversations/\(uuid)/messages", body: [
                                "message": "↪️ Forwarded: \(messageText)",
                                "body": "↪️ Forwarded: \(messageText)",
                                "type": "text"
                            ])
                            dismiss()
                        }
                    } label: {
                        HStack {
                            StaffAvatarView(url: t.string("avatar"), name: title, size: 40)
                            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(StaffTheme.ink)
                            Spacer()
                            Image(systemName: "paperplane.fill").foregroundStyle(StaffTheme.rose)
                        }
                    }
                    .listRowBackground(StaffTheme.surface)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationTitle("Forward Message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                if let res = try? await StaffAPIClient.shared.get("v1/chat/conversations") {
                    targets = res.dictArray("data").isEmpty ? res.dictArray("conversations") : res.dictArray("data")
                }
                isLoading = false
            }
        }
    }
}

// MARK: - Social Contact Profile Sheet

struct StaffContactProfileSheet: View {
    @Environment(\.dismiss) private var dismiss
    let peerUserId: Int
    let peerName: String
    let peerAvatar: String
    let peerPhone: String
    let peerRole: String
    var convKey: String = ""
    var conversationUuid: String = ""
    var conversationId: Int = 0
    var onBlockedPeer: (() -> Void)? = nil

    @State private var socialProfile: [String: Any] = [:]
    @State private var isFollowing = false
    @State private var selectedTab = "🎬 Reels"
    @State private var isBlocked = false
    @State private var moderationBanner: String?
    @State private var lightboxItem: StaffLightboxItem?

    private var cleanHandle: String {
        let h = peerName.lowercased().replacingOccurrences(of: " ", with: "").filter { $0.isLetter || $0.isNumber }
        return h.isEmpty ? "lipslayuser" : h
    }

    private var profileReels: [[String: Any]] {
        let list = socialProfile.dictArray("reels")
        return list.isEmpty ? socialProfile.dictArray("videos") : list
    }

    private var profilePhotos: [[String: Any]] {
        let list = socialProfile.dictArray("photos")
        return list.isEmpty ? socialProfile.dictArray("posts") : list
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let banner = moderationBanner {
                        Text(banner)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(10)
                            .background(StaffTheme.gold)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    StaffAvatarView(url: peerAvatar, name: peerName, size: 84)
                        .overlay(Circle().stroke(StaffTheme.gold, lineWidth: 2))

                    VStack(spacing: 4) {
                        Text(peerName)
                            .font(.title3.weight(.heavy))
                            .foregroundStyle(StaffTheme.ink)
                        Text("@\(cleanHandle) • \(peerRole.capitalized)")
                            .font(.caption)
                            .foregroundStyle(StaffTheme.gold)
                        if peerRole.lowercased().contains("customer") && peerUserId > 0 {
                            Text(StaffPhoneMasker.blindClientCode(id: peerUserId))
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(StaffTheme.emerald)
                        }
                        Text("🔗 lipslay.ae/\(cleanHandle)")
                            .font(.caption2)
                            .foregroundStyle(StaffTheme.textMuted)
                    }

                    HStack(spacing: 0) {
                        statCol(value: "\(socialProfile.int("posts_count", fallback: profileReels.count + profilePhotos.count))", label: "Posts")
                        statCol(value: "\(socialProfile.int("followers_count", fallback: 0))", label: "Followers")
                        statCol(value: "\(socialProfile.int("following_count", fallback: 0))", label: "Following")
                        statCol(value: "\(socialProfile.int("likes_count", fallback: 0))", label: "Likes")
                    }
                    .padding(.vertical, 10)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    HStack(spacing: 10) {
                        Button {
                            isFollowing.toggle()
                            if peerUserId > 0 {
                                Task {
                                    if let _ = try? await StaffAPIClient.shared.post("experts/\(peerUserId)/follow") {
                                        return
                                    }
                                    _ = try? await StaffAPIClient.shared.post("v1/users/\(peerUserId)/follow")
                                }
                            }
                        } label: {
                            Text(isFollowing ? "✓ Following" : "+ Follow")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(isFollowing ? StaffTheme.ink : .white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(isFollowing ? StaffTheme.surfaceElevated : StaffTheme.rose)
                                .clipShape(Capsule())
                        }

                        ShareLink(item: "Check out \(peerName) on Lipslay: https://lipslay.ae/\(cleanHandle)") {
                            Label("Share", systemImage: "square.and.arrow.up")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(StaffTheme.ink)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(StaffTheme.surfaceElevated)
                                .clipShape(Capsule())
                        }
                    }

                    HStack(spacing: 10) {
                        ForEach(["🎬 Reels", "🖼️ Photos"], id: \.self) { tab in
                            Button {
                                selectedTab = tab
                            } label: {
                                Text(tab)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(selectedTab == tab ? .black : StaffTheme.ink)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(selectedTab == tab ? StaffTheme.gold : StaffTheme.surface)
                                    .clipShape(Capsule())
                            }
                        }
                    }

                    let activeItems = selectedTab == "🎬 Reels" ? profileReels : profilePhotos
                    if activeItems.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: selectedTab == "🎬 Reels" ? "play.rectangle.on.rectangle" : "photo.on.rectangle.angled")
                                .font(.title2)
                                .foregroundStyle(StaffTheme.textMuted)
                            Text(selectedTab == "🎬 Reels" ? "No reels shared yet" : "No photos shared yet")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(StaffTheme.textMuted)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                        .background(StaffTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    } else {
                        LazyVGrid(
                            columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)],
                            spacing: 6
                        ) {
                            ForEach(Array(activeItems.enumerated()), id: \.offset) { _, item in
                                let rawThumb = item.string("thumbnail_url", fallback: item.string("thumb_url", fallback: item.string("image", fallback: item.string("media_url"))))
                                let rawPlay = item.string("video_url", fallback: item.string("media_url", fallback: rawThumb))
                                let thumbUrl = StaffMediaURL.resolve(rawThumb)
                                let playUrl = StaffMediaURL.resolve(rawPlay)
                                Button {
                                    if !playUrl.isEmpty {
                                        lightboxItem = StaffLightboxItem(url: playUrl, title: peerName)
                                    }
                                } label: {
                                    ZStack(alignment: .bottomTrailing) {
                                        if !thumbUrl.isEmpty, let u = URL(string: thumbUrl) {
                                            AsyncImage(url: u) { phase in
                                                if case .success(let img) = phase {
                                                    img.resizable().scaledToFill()
                                                } else {
                                                    StaffTheme.surfaceElevated
                                                }
                                            }
                                            .frame(height: 112)
                                            .clipped()
                                        } else {
                                            ZStack {
                                                StaffTheme.surfaceElevated
                                                Image(systemName: selectedTab == "🎬 Reels" ? "play.circle.fill" : "photo")
                                                    .foregroundStyle(StaffTheme.gold)
                                            }
                                            .frame(height: 112)
                                        }
                                        if selectedTab == "🎬 Reels" {
                                            Image(systemName: "play.fill")
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(.white)
                                                .padding(5)
                                                .background(Color.black.opacity(0.6))
                                                .clipShape(Circle())
                                                .padding(5)
                                        }
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        Menu {
                            ForEach(["Spam", "Inappropriate Content", "Harassment or Abuse"], id: \.self) { reason in
                                Button(reason) {
                                    reportContact(reason: reason)
                                }
                            }
                        } label: {
                            Label("Report User", systemImage: "flag.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(StaffTheme.ink)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(StaffTheme.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(StaffTheme.border, lineWidth: 1))
                        }

                        Button {
                            toggleBlockContact()
                        } label: {
                            Label(isBlocked ? "Unblock User" : "Block User", systemImage: "hand.raised.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(isBlocked ? StaffTheme.ink : .white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(isBlocked ? StaffTheme.surfaceElevated : Color.red.opacity(0.85))
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }

                    Text("Verified Lipslay Community Profile")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                        .padding(.top, 4)
                }
                .padding(20)
            }
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationTitle("Contact Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $lightboxItem) { item in
                StaffMediaLightboxSheet(url: item.url, title: item.title)
            }
            .task {
                isBlocked = StaffModerationStore.isConversationBlocked(
                    id: convKey,
                    uuid: conversationUuid,
                    convId: conversationId,
                    peerUserId: peerUserId
                )
                if peerUserId > 0, let res = try? await StaffAPIClient.shared.get("v1/social-profile/\(peerUserId)") {
                    socialProfile = res.dict("profile") ?? res.dict("data") ?? res
                    isFollowing = socialProfile.bool("is_following")
                }
            }
        }
    }

    private func reportContact(reason: String) {
        moderationBanner = "Report submitted (\(reason)). Our safety team will review within 24h."
        let targetId = !conversationUuid.isEmpty ? conversationUuid : "\(peerUserId)"
        Task {
            await StaffModerationStore.reportContent(
                targetType: "user_profile",
                targetId: targetId,
                reportedUserId: peerUserId,
                reason: reason
            )
        }
    }

    private func toggleBlockContact() {
        let newBlocked = !isBlocked
        isBlocked = newBlocked
        StaffModerationStore.setBlocked(
            blocked: newBlocked,
            userId: peerUserId,
            convKey: convKey,
            uuid: conversationUuid,
            convId: conversationId
        )
        if peerUserId > 0 {
            Task {
                await StaffModerationStore.syncBlockServer(userId: peerUserId, blocked: newBlocked, reason: "blocked_from_contact_profile")
            }
        }
        if newBlocked {
            dismiss()
            onBlockedPeer?()
        } else {
            moderationBanner = "\(peerName) has been unblocked."
        }
    }

    private func statCol(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.subheadline.weight(.heavy)).foregroundStyle(StaffTheme.ink)
            Text(label).font(.system(size: 10)).foregroundStyle(StaffTheme.textMuted)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - PIN-Locked Chat Vault Sheet (`StaffChatVaultPinSheet`)

private enum StaffChatVaultPinStore {
    private static let key = "staff_chat_vault_pin"

    static func sha256Hex(_ pin: String) -> String {
        let digest = SHA256.hash(data: Data(pin.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func migrateLegacyIfNeeded() {
        let defaults = UserDefaults.standard
        if let legacyPin = defaults.string(forKey: key), !legacyPin.isEmpty {
            if (StaffKeychainStore.read(key) ?? "").isEmpty {
                let hash = legacyPin.count == 64 ? legacyPin : sha256Hex(legacyPin)
                _ = StaffKeychainStore.save(key, value: hash)
            }
            defaults.removeObject(forKey: key)
        }
    }

    static var hasPin: Bool {
        migrateLegacyIfNeeded()
        return !(StaffKeychainStore.read(key) ?? "").isEmpty
    }

    static func savePin(_ pin: String) {
        let hash = sha256Hex(pin)
        _ = StaffKeychainStore.save(key, value: hash)
        UserDefaults.standard.removeObject(forKey: key)
    }

    static func verifyPin(_ pin: String) -> Bool {
        migrateLegacyIfNeeded()
        guard let savedHash = StaffKeychainStore.read(key), !savedHash.isEmpty else {
            return false
        }
        return sha256Hex(pin) == savedHash
    }
}

struct StaffChatVaultPinSheet: View {
    @Environment(\.dismiss) private var dismiss
    let isSetupMode: Bool
    let onUnlockedOrSet: () -> Void

    @State private var pinInput: String = ""
    @State private var confirmPinInput: String = ""
    @State private var errorText: String?
    @State private var isBiometricBusy = false

    private var hasExistingPin: Bool {
        StaffChatVaultPinStore.hasPin
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Circle()
                    .fill(StaffTheme.gold.opacity(0.16))
                    .frame(width: 72, height: 72)
                    .overlay(
                        Image(systemName: isSetupMode || !hasExistingPin ? "lock.badge.clock.fill" : "lock.shield.fill")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundStyle(StaffTheme.gold)
                    )
                    .padding(.top, 12)

                VStack(spacing: 6) {
                    Text(isSetupMode || !hasExistingPin ? "Set 4-Digit Vault PIN" : "Unlock Chat Vault")
                        .font(.title3.weight(.heavy))
                        .foregroundStyle(StaffTheme.ink)
                    Text(isSetupMode || !hasExistingPin
                         ? "Protect private client & partner conversations with a 4-digit PIN."
                         : "Enter your 4-digit Vault PIN or authenticate with Face ID / Touch ID.")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }

                if let err = errorText {
                    Text(err)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(StaffPalette.danger)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }

                VStack(spacing: 12) {
                    SecureField("4-Digit PIN", text: $pinInput)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.center)
                        .font(.title3.monospacedDigit().weight(.heavy))
                        .padding(14)
                        .background(StaffTheme.surfaceElevated)
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .onChange(of: pinInput) { _, val in
                            let digits = String(val.filter(\.isNumber).prefix(4))
                            if digits != val { pinInput = digits }
                        }

                    if isSetupMode || !hasExistingPin {
                        SecureField("Confirm 4-Digit PIN", text: $confirmPinInput)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.center)
                            .font(.title3.monospacedDigit().weight(.heavy))
                            .padding(14)
                            .background(StaffTheme.surfaceElevated)
                            .foregroundStyle(StaffTheme.ink)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .onChange(of: confirmPinInput) { _, val in
                                let digits = String(val.filter(\.isNumber).prefix(4))
                                if digits != val { confirmPinInput = digits }
                            }
                    }
                }
                .padding(.horizontal, 36)

                Button {
                    submitPin()
                } label: {
                    Text(isSetupMode || !hasExistingPin ? "Save PIN & Unlock Vault" : "Unlock with PIN")
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(StaffTheme.gold)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .padding(.horizontal, 36)

                if !isSetupMode && hasExistingPin {
                    Button {
                        authenticateBiometric()
                    } label: {
                        HStack(spacing: 8) {
                            if isBiometricBusy {
                                ProgressView().tint(StaffTheme.rose)
                            } else {
                                Image(systemName: "faceid")
                            }
                            Text("Unlock with Face ID / Touch ID")
                                .fontWeight(.bold)
                        }
                        .font(.subheadline)
                        .foregroundStyle(StaffTheme.rose)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(StaffTheme.rose.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .disabled(isBiometricBusy)
                    .padding(.horizontal, 36)
                }

                Spacer()
            }
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationTitle("Chat Vault Security")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func submitPin() {
        errorText = nil
        guard pinInput.count == 4 else {
            errorText = "Please enter exactly 4 digits."
            return
        }
        if isSetupMode || !hasExistingPin {
            guard pinInput == confirmPinInput else {
                errorText = "PINs do not match. Please re-enter."
                return
            }
            StaffChatVaultPinStore.savePin(pinInput)
            onUnlockedOrSet()
            dismiss()
        } else {
            if StaffChatVaultPinStore.verifyPin(pinInput) {
                onUnlockedOrSet()
                dismiss()
            } else {
                errorText = "Incorrect PIN. Try again or use Face ID."
                pinInput = ""
            }
        }
    }

    private func authenticateBiometric() {
        guard !isBiometricBusy else { return }
        isBiometricBusy = true
        errorText = nil
        let context = LAContext()
        var authError: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) {
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock Lipslay Chat Vault") { success, err in
                Task { @MainActor in
                    isBiometricBusy = false
                    if success {
                        onUnlockedOrSet()
                        dismiss()
                    } else {
                        errorText = err?.localizedDescription ?? "Biometric authentication failed."
                    }
                }
            }
        } else {
            isBiometricBusy = false
            errorText = authError?.localizedDescription ?? "Biometric authentication unavailable on this device."
        }
    }
}

// MARK: - Cross-OS Interactive Poll Creator (`StaffCreatePollSheet`)

struct StaffCreatePollSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onSendPoll: (String, [String], Bool) -> Void

    @State private var question: String = ""
    @State private var options: [String] = ["", ""]
    @State private var allowMultiple: Bool = false
    @State private var validationError: String?

    var body: some View {
        NavigationStack {
            Form {
                if let err = validationError {
                    Section {
                        Text(err)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffPalette.danger)
                    }
                }

                Section("Poll Question") {
                    TextField("Ask clients or team a question...", text: $question, axis: .vertical)
                        .lineLimit(2...4)
                }

                Section("Options (2 to 6)") {
                    ForEach(options.indices, id: \.self) { idx in
                        HStack(spacing: 8) {
                            Text("\(idx + 1).")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(StaffTheme.gold)
                            TextField(
                                "Option \(idx + 1)",
                                text: Binding(
                                    get: { idx < options.count ? options[idx] : "" },
                                    set: { if idx < options.count { options[idx] = $0 } }
                                )
                            )
                            if options.count > 2 {
                                Button(role: .destructive) {
                                    if options.count > 2, idx < options.count {
                                        options.remove(at: idx)
                                    }
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(StaffPalette.danger)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if options.count < 6 {
                        Button {
                            options.append("")
                        } label: {
                            Label("Add Option (\(options.count)/6)", systemImage: "plus.circle.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(StaffTheme.gold)
                        }
                    }
                }

                Section("Poll Settings") {
                    Toggle("Allow multiple answers", isOn: $allowMultiple)
                        .tint(StaffTheme.rose)
                }

                Section {
                    Button {
                        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanOpts = options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                        guard !q.isEmpty else {
                            validationError = "Please enter a poll question."
                            return
                        }
                        guard cleanOpts.count >= 2 else {
                            validationError = "Please enter at least 2 poll options."
                            return
                        }
                        onSendPoll(q, cleanOpts, allowMultiple)
                        dismiss()
                    } label: {
                        HStack {
                            Spacer()
                            Label("Send Poll", systemImage: "chart.bar.doc.horizontal.fill")
                                .font(.subheadline.weight(.heavy))
                                .foregroundStyle(.white)
                            Spacer()
                        }
                        .padding(.vertical, 6)
                        .background(StaffTheme.rose)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .navigationTitle("Create Poll")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Scheduled Messages Outbox & Composer Sheet (`StaffScheduledOutboxStore` + `StaffScheduleMessageSheet`)

struct StaffScheduledMessageItem: Identifiable, Codable, Hashable {
    let id: String
    let conversationId: Int
    let conversationUuid: String
    let peerTitle: String
    let isBroadcastThread: Bool
    let text: String
    let scheduledAtISO: String
    let scheduledEpoch: TimeInterval
}

@MainActor
enum StaffScheduledOutboxStore {
    private static let storageKey = "staff_chat_scheduled_outbox_v1"

    static func allItems() -> [StaffScheduledMessageItem] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([StaffScheduledMessageItem].self, from: data) else {
            return []
        }
        return decoded.sorted { $0.scheduledEpoch < $1.scheduledEpoch }
    }

    static func items(forConversationId convId: Int, uuid: String) -> [StaffScheduledMessageItem] {
        allItems().filter { item in
            (convId > 0 && item.conversationId == convId) || (!uuid.isEmpty && item.conversationUuid == uuid)
        }
    }

    static func enqueue(_ item: StaffScheduledMessageItem) {
        var list = allItems()
        list.append(item)
        save(list)
    }

    static func remove(id: String) {
        var list = allItems()
        list.removeAll { $0.id == id }
        save(list)
    }

    private static func save(_ list: [StaffScheduledMessageItem]) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    @discardableResult
    static func dispatchDueMessages() async -> Int {
        let nowEpoch = Date().timeIntervalSince1970
        let list = allItems()
        let due = list.filter { $0.scheduledEpoch <= nowEpoch }
        guard !due.isEmpty else { return 0 }

        var sentCount = 0
        for item in due {
            let payload: [String: Any] = [
                "message": item.text,
                "body": item.text,
                "type": "text",
                "scheduled_at": item.scheduledAtISO
            ]
            var sent = false
            if item.isBroadcastThread && !item.conversationUuid.isEmpty {
                if (try? await StaffAPIClient.shared.post("messenger/broadcasts/\(item.conversationUuid)/send", body: payload)) != nil {
                    sent = true
                }
            }
            let idToTry = item.conversationId > 0 ? "\(item.conversationId)" : (Int(item.conversationUuid) != nil ? item.conversationUuid : "")
            if !sent && !idToTry.isEmpty {
                if (try? await StaffAPIClient.shared.post("v1/chat/conversations/\(idToTry)/messages", body: payload)) != nil {
                    sent = true
                }
            }
            if !sent && !item.conversationUuid.isEmpty {
                if (try? await StaffAPIClient.shared.post("messenger/conversations/\(item.conversationUuid)/messages", body: payload)) != nil {
                    sent = true
                }
            }
            if sent {
                remove(id: item.id)
                sentCount += 1
            }
        }
        return sentCount
    }
}

struct StaffScheduleMessageSheet: View {
    @Environment(\.dismiss) private var dismiss
    let initialText: String
    let conversationId: Int
    let conversationUuid: String
    let peerTitle: String
    let isBroadcastThread: Bool
    let onScheduled: (String) -> Void
    let onQueueChanged: () -> Void

    @State private var messageText: String = ""
    @State private var scheduledDate: Date = Date().addingTimeInterval(900)
    @State private var queuedItems: [StaffScheduledMessageItem] = []
    @State private var validationError: String?

    var body: some View {
        NavigationStack {
            Form {
                if let err = validationError {
                    Section {
                        Text(err)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffPalette.danger)
                    }
                }

                Section("Schedule New Message to \(peerTitle)") {
                    TextField("Write message to send later...", text: $messageText, axis: .vertical)
                        .lineLimit(2...5)

                    DatePicker(
                        "Send Date & Time",
                        selection: $scheduledDate,
                        in: Date().addingTimeInterval(60)...,
                        displayedComponents: [.date, .hourAndMinute]
                    )

                    HStack(spacing: 8) {
                        presetChip("In 15m") { scheduledDate = Date().addingTimeInterval(900) }
                        presetChip("In 1h") { scheduledDate = Date().addingTimeInterval(3600) }
                        presetChip("Tomorrow 9 AM") {
                            let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
                            scheduledDate = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
                        }
                    }

                    Button {
                        scheduleNow()
                    } label: {
                        HStack {
                            Spacer()
                            Label("Add to Scheduled Outbox", systemImage: "calendar.badge.clock")
                                .font(.subheadline.weight(.heavy))
                                .foregroundStyle(.black)
                            Spacer()
                        }
                        .padding(.vertical, 8)
                        .background(StaffTheme.gold)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .listRowBackground(Color.clear)
                }

                Section("Pending Scheduled Outbox (\(queuedItems.count))") {
                    if queuedItems.isEmpty {
                        Text("No scheduled messages queued for this chat.")
                            .font(.caption)
                            .foregroundStyle(StaffTheme.textMuted)
                    } else {
                        ForEach(queuedItems) { item in
                            HStack(alignment: .top, spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.text)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(StaffTheme.ink)
                                    Text("Scheduled: \(formattedDate(epoch: item.scheduledEpoch))")
                                        .font(.caption2)
                                        .foregroundStyle(StaffTheme.gold)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    StaffScheduledOutboxStore.remove(id: item.id)
                                    reloadQueue()
                                    onQueueChanged()
                                } label: {
                                    Image(systemName: "trash.fill")
                                        .foregroundStyle(StaffPalette.danger)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle("Schedule Send")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                if messageText.isEmpty {
                    messageText = initialText
                }
                reloadQueue()
            }
        }
    }

    private func presetChip(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.caption2.weight(.bold))
                .foregroundStyle(StaffTheme.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(StaffTheme.surfaceElevated)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func reloadQueue() {
        queuedItems = StaffScheduledOutboxStore.items(forConversationId: conversationId, uuid: conversationUuid)
    }

    private func scheduleNow() {
        validationError = nil
        let clean = messageText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            validationError = "Please enter a message to schedule."
            return
        }
        guard scheduledDate.timeIntervalSinceNow > 30 else {
            validationError = "Please select a future time at least 1 minute from now."
            return
        }
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]
        let isoString = isoFormatter.string(from: scheduledDate)

        let item = StaffScheduledMessageItem(
            id: UUID().uuidString,
            conversationId: conversationId,
            conversationUuid: conversationUuid,
            peerTitle: peerTitle,
            isBroadcastThread: isBroadcastThread,
            text: clean,
            scheduledAtISO: isoString,
            scheduledEpoch: scheduledDate.timeIntervalSince1970
        )
        StaffScheduledOutboxStore.enqueue(item)
        messageText = ""
        reloadQueue()
        onScheduled(clean)
        dismiss()
    }

    private func formattedDate(epoch: TimeInterval) -> String {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        return df.string(from: Date(timeIntervalSince1970: epoch))
    }
}
