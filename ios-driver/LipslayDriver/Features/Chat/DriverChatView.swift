import SwiftUI
import UIKit
import AVFoundation
import AVKit
import Photos
import PhotosUI
import Contacts
import MapKit
import CryptoKit
import Combine
import UniformTypeIdentifiers

// MARK: - Models & Strict Driver Privacy Isolation (`LOCK-140` / `LOCK-143` / `LOCK-171`)

struct DriverLightboxItem: Identifiable {
    let id = UUID()
    let url: String
    let title: String
}

struct DriverConversation: Identifiable, Hashable {
    let id: String
    let conversationId: Int
    let uuid: String
    var title: String
    let subtitle: String
    let avatar: String
    let time: String
    let unread: Int
    let isGroup: Bool
    let isBroadcast: Bool
    let isOnline: Bool
    let peerPhone: String
    let peerRole: String
    let bookingId: Int
    var isPinned: Bool
    var isMuted: Bool
    var lastMessageSenderId: Int = 0
    var peerUserId: Int = 0
    var lastDeliveryStatus: String = "sent"

    var isDirect: Bool {
        !isGroup && !isBroadcast && bookingId == 0
    }

    private static let blockedTestNames: [String] = [
        "walk-in customer", "captain driver e2e", "mudasir e2e", "free caller nonbuyer",
        "lock113 sync customer", "customer 3", "test customer", "verification client"
    ]

    private static let blockedCustomerRoles: Set<String> = [
        "customer", "client", "user", "buyer", "member", "vip member", "vip_member", "guest"
    ]

    /// LOCK-140 + LOCK-143 Strict Isolation:
    /// Unconditionally blocks ALL `customer`, `client`, `user`, and `buyer` threads (EVEN when `bookingId > 0`!)
    /// so zero customer chats ever appear in Driver's inbox!
    var isAllowedForDriverViewer: Bool {
        let roleLower = peerRole.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if Self.blockedCustomerRoles.contains(roleLower) {
            return false
        }
        for blocked in ["customer", "client", "buyer"] where roleLower.contains(blocked) {
            return false
        }
        let lowerTitle = title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if Self.blockedTestNames.contains(where: { lowerTitle.contains($0) }) {
            return false
        }
        if lowerTitle.hasPrefix("website guest #") || lowerTitle == "valued client" {
            return false
        }
        let lowerSub = subtitle.lowercased()
        if lowerSub.contains("📲 whatsapp cta click") {
            return false
        }
        let myId = UserDefaults.standard.integer(forKey: "lipslay_driver_user_id")
        if myId > 0 && peerUserId == myId && !isGroup && !isBroadcast {
            return false
        }
        return true
    }

    static func parse(_ dict: [String: Any]) -> DriverConversation {
        let convId = dict.int("id") > 0 ? dict.int("id") : dict.int("conversation_id")
        let rawUuid = dict.string("uuid").isEmpty ? dict.string("conversation_uuid") : dict.string("uuid")
        let resolvedUuid = rawUuid.isEmpty ? (convId > 0 ? "\(convId)" : UUID().uuidString) : rawUuid
        let uniqueId = convId > 0 ? "conv_\(convId)" : "uuid_\(resolvedUuid)"

        let peer = dict.dict("peer")
        let provider = dict.dict("provider")
        let providerStaff = provider?.dict("staff")
        let booking = dict.dict("booking")

        var resolvedTitle = peer?.string("name") ?? ""
        if resolvedTitle.isEmpty {
            resolvedTitle = providerStaff?.string("name") ?? provider?.string("name") ?? ""
        }
        if resolvedTitle.isEmpty {
            resolvedTitle = dict.string("peer_name", fallback: dict.string("title", fallback: dict.string("name", fallback: dict.string("participant_name"))))
        }
        if resolvedTitle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "google" {
            resolvedTitle = "Salon Expert / Dispatch"
        }
        if resolvedTitle.isEmpty {
            resolvedTitle = "Salon Expert / Dispatch"
        }

        if let customAlias = UserDefaults.standard.string(forKey: "driver_chat_alias_\(uniqueId)"), !customAlias.isEmpty {
            resolvedTitle = customAlias
        }

        var resolvedAvatar = peer?.string("avatar", fallback: peer?.string("image") ?? "") ?? ""
        if resolvedAvatar.isEmpty {
            resolvedAvatar = dict.string("avatar", fallback: dict.string("participant_avatar"))
        }
        if resolvedAvatar.isEmpty {
            resolvedAvatar = providerStaff?.string("avatar") ?? provider?.string("avatar") ?? ""
        }

        var lastMsgText = ""
        var lastMsgTime = ""
        var lastSenderId = dict.int("last_sender_id")
        var lastDelivStatus = dict.string("last_message_status", fallback: "sent").lowercased()
        if let lastMsgDict = dict.dict("last_message") {
            if lastSenderId == 0 {
                lastSenderId = lastMsgDict.int("sender_id") > 0 ? lastMsgDict.int("sender_id") : (lastMsgDict.dict("sender")?.int("id") ?? 0)
            }
            if lastMsgDict["read_at"] != nil && !(lastMsgDict["read_at"] is NSNull) || lastMsgDict.bool("is_read") {
                lastDelivStatus = "read"
            } else if lastMsgDict["delivered_at"] != nil && !(lastMsgDict["delivered_at"] is NSNull) || lastMsgDict.bool("is_delivered") {
                lastDelivStatus = "delivered"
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
            lastMsgText = "Tap to coordinate dispatch"
        } else {
            lastMsgText = lastMsgText
                .replacingOccurrences(of: "*BOOKING CONFIRMED*", with: "📅 Booking Confirmed")
                .replacingOccurrences(of: "*", with: "")
                .replacingOccurrences(of: "\\(\\([^)]*\\)\\)", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if lastMsgText.isEmpty { lastMsgText = "Tap to coordinate dispatch" }
        }
        if lastMsgTime.isEmpty {
            lastMsgTime = dict.string("updated_at_human", fallback: dict.string("last_message_at", fallback: dict.string("updated_at")))
        }
        if lastMsgTime.count > 16 {
            lastMsgTime = String(lastMsgTime.prefix(16)).replacingOccurrences(of: "T", with: " ")
        }

        var role = peer?.string("role", fallback: peer?.string("entity_type", fallback: dict.string("peer_role", fallback: dict.string("participant_entity_type", fallback: dict.string("type")))) ?? "") ?? ""
        role = role.lowercased()
        if role.isEmpty {
            if dict.dict("customer") != nil && providerStaff == nil && peer == nil {
                role = "customer"
            } else {
                role = "staff"
            }
        }

        let phone = peer?.string("phone", fallback: providerStaff?.string("phone") ?? "") ?? ""
        let unreadCount = dict.int("unread_count") > 0 ? dict.int("unread_count") : dict.int("unread")
        let isGroup = dict.bool("is_group") || role == "group"
        let isBroadcast = dict.bool("is_broadcast") || role == "broadcast"
        let isOnline = dict.bool("is_online") || (peer?.bool("is_online") ?? false)
        let bookingId = dict.int("booking_id") > 0 ? dict.int("booking_id") : (booking?.int("id") ?? dict.int("order_id"))
        let isPinned = dict.bool("is_pinned") || UserDefaults.standard.bool(forKey: "driver_chat_pin_\(uniqueId)")
        let isMuted = dict.bool("is_muted") || UserDefaults.standard.bool(forKey: "driver_chat_mute_\(uniqueId)")
        let peerUid = peer?.int("id") ?? dict.int("peer_id")

        return DriverConversation(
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
            peerPhone: phone,
            peerRole: role,
            bookingId: bookingId,
            isPinned: isPinned,
            isMuted: isMuted,
            lastMessageSenderId: lastSenderId,
            peerUserId: peerUid,
            lastDeliveryStatus: lastDelivStatus
        )
    }
}

struct DriverChatPollData: Hashable {
    var question: String
    var options: [String]
    var allowMultiple: Bool
    var counts: [Int]
    var myVotes: Set<Int>

    var totalVotes: Int {
        counts.reduce(0, +)
    }

    static func parse(dict: [String: Any], type: String, body: String) -> DriverChatPollData? {
        var metaObj = dict.dict("poll") ?? dict.dict("meta")
        if metaObj == nil, let rawMeta = dict["meta"] as? String,
           let jsonData = rawMeta.data(using: .utf8),
           let parsedMeta = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] {
            metaObj = parsedMeta
        }

        let isExplicitPoll = type == "poll"
            || (metaObj?.string("type").lowercased() == "poll")
            || (dict.dict("poll") != nil)
            || body.hasPrefix("📊 Poll:")

        guard isExplicitPoll else { return nil }

        let source = metaObj ?? dict
        var question = source.string("question", fallback: dict.string("question"))
        var options: [String] = []
        var counts: [Int] = []
        var myVotes: Set<Int> = []
        let allowMultiple = source.bool("allow_multiple", fallback: dict.bool("allow_multiple"))

        if let strOptions = source["options"] as? [String] {
            options = strOptions.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        } else if let topStrOptions = dict["options"] as? [String] {
            options = topStrOptions.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        } else {
            let optDicts = source.dictArray("options").isEmpty ? dict.dictArray("options") : source.dictArray("options")
            if !optDicts.isEmpty {
                for (idx, item) in optDicts.enumerated() {
                    let text = item.string("text", fallback: item.string("option", fallback: item.string("label", fallback: item.string("title"))))
                    if !text.isEmpty {
                        options.append(text)
                        counts.append(max(0, item.int("votes_count", fallback: item.int("votes", fallback: item.int("count")))))
                        if item.bool("voted") || item.bool("is_voted") || item.bool("selected") {
                            myVotes.insert(idx)
                        }
                    }
                }
            }
        }

        // Fallback parse from `"📊 Poll: <question>\n1. <opt1>\n2. <opt2>"`
        if options.isEmpty && body.contains("📊 Poll:") {
            let lines = body.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if let first = lines.first {
                let cleanedQ = first.replacingOccurrences(of: "📊 Poll:", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                if question.isEmpty && !cleanedQ.isEmpty {
                    question = cleanedQ
                }
            }
            for line in lines.dropFirst() {
                if let dotRange = line.range(of: #"^\d+\.\s*"#, options: .regularExpression) {
                    let optText = String(line[dotRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !optText.isEmpty {
                        options.append(optText)
                    }
                }
            }
        }

        guard !options.isEmpty else { return nil }
        if question.isEmpty { question = "Team Poll" }

        // Parse vote counts if not already populated from option dicts
        if counts.count != options.count {
            counts = Array(repeating: 0, count: options.count)
            let rawCounts = source["counts"] ?? source["vote_counts"] ?? source["results"] ?? dict["counts"] ?? dict["vote_counts"]
            if let intArr = rawCounts as? [Int] {
                for (i, c) in intArr.enumerated() where i < counts.count {
                    counts[i] = max(0, c)
                }
            } else if let numArr = rawCounts as? [NSNumber] {
                for (i, c) in numArr.enumerated() where i < counts.count {
                    counts[i] = max(0, c.intValue)
                }
            } else if let countMap = rawCounts as? [String: Any] {
                for (i, optText) in options.enumerated() {
                    let byIdx = countMap.int("\(i)", fallback: -1)
                    if byIdx >= 0 {
                        counts[i] = byIdx
                    } else {
                        counts[i] = max(0, countMap.int(optText))
                    }
                }
            }
        }

        // Parse user's own votes
        if let myInt = source["my_vote"] as? Int, myInt >= 0, myInt < options.count {
            myVotes.insert(myInt)
        } else if let myIntTop = dict["my_vote"] as? Int, myIntTop >= 0, myIntTop < options.count {
            myVotes.insert(myIntTop)
        }
        let myArr = (source["my_votes"] as? [Int])
            ?? (source["user_votes"] as? [Int])
            ?? (dict["my_votes"] as? [Int])
            ?? (dict["user_votes"] as? [Int])
            ?? []
        for idx in myArr where idx >= 0 && idx < options.count {
            myVotes.insert(idx)
        }

        return DriverChatPollData(
            question: question,
            options: options,
            allowMultiple: allowMultiple,
            counts: counts,
            myVotes: myVotes
        )
    }
}

struct DriverChatMessageItem: Identifiable, Hashable {
    let id: Int
    var uuid: String = ""
    let senderId: Int
    let senderName: String
    var body: String
    let type: String
    let mediaUrl: String
    let time: String
    let dateHeaderLabel: String
    let createdTimestamp: TimeInterval
    let isMe: Bool
    var deliveryStatus: String = "sent" // "sent" | "delivered" | "read"
    var isEdited: Bool = false
    var reactions: [String]
    let replyToSnippet: String
    var isStarred: Bool
    var isViewOnce: Bool = false
    var isViewOnceOpened: Bool = false
    var latitude: Double? = nil
    var longitude: Double? = nil
    var durationSeconds: Int = 0
    var pollData: DriverChatPollData? = nil

    var isPollBubble: Bool {
        type == "poll" || pollData != nil || body.hasPrefix("📊 Poll:")
    }

    var actionKey: String {
        uuid.isEmpty ? "\(id)" : uuid
    }

    var canEditWithin15Minutes: Bool {
        guard isMe, mediaUrl.isEmpty, !isViewOnce, !isMissedCallBubble else { return false }
        let elapsed = Date().timeIntervalSince1970 - createdTimestamp
        return elapsed >= 0 && elapsed <= 900.0
    }

    var isMissedCallBubble: Bool {
        let lower = body.lowercased()
        return type == "missed_call"
            || lower.contains("missed voice call")
            || lower.contains("missed video call")
            || lower.contains("missed call")
    }

    var isStructuredBookingCard: Bool {
        body.contains("*BOOKING CONFIRMED*") || (body.contains("Order #") && body.contains("Service:"))
    }

    static func parse(_ dict: [String: Any], currentUserId: Int) -> DriverChatMessageItem {
        let id = dict.int("id") > 0 ? dict.int("id") : Int.random(in: 100000...899999)
        let msgUuid = dict.string("uuid", fallback: dict.string("message_uuid"))
        let senderObj = dict.dict("sender") ?? dict.dict("user")
        let senderId = dict.int("sender_id") > 0 ? dict.int("sender_id") : (dict.int("user_id") > 0 ? dict.int("user_id") : (senderObj?.int("id") ?? 0))
        let senderName = dict.string("sender_name", fallback: senderObj?.string("name") ?? "")
        let isMeFlag = dict.bool("is_me") || dict.bool("is_sender") || dict.string("sender_type").lowercased() == "driver" || (currentUserId > 0 && senderId == currentUserId)

        let body = dict.string("body", fallback: dict.string("message", fallback: dict.string("text", fallback: dict.string("content"))))
        let type = dict.string("type", fallback: "text").lowercased()

        var mediaUrl = dict.string("media_url", fallback: dict.string("attachment_url", fallback: dict.string("image_url", fallback: dict.string("file_url", fallback: dict.string("audio_url", fallback: dict.string("video_url"))))))
        if mediaUrl.isEmpty, let firstAtt = dict.dictArray("attachments").first {
            mediaUrl = firstAtt.string("url", fallback: firstAtt.string("file_url", fallback: firstAtt.string("path")))
        }

        let isoCreated = dict.string("created_at")
        let parsedDate = Self.parseServerDate(isoCreated)
        let dateHeader = Self.formatDateHeader(parsedDate)
        let createdTs = parsedDate?.timeIntervalSince1970 ?? Date().timeIntervalSince1970

        var rawTime = dict.string("created_at_human", fallback: dict.string("time", fallback: isoCreated))
        if let parsedDate {
            let tf = DateFormatter()
            tf.dateFormat = "HH:mm"
            tf.timeZone = TimeZone(identifier: "Asia/Dubai") ?? .current
            rawTime = tf.string(from: parsedDate)
        } else if rawTime.count > 16 {
            rawTime = String(rawTime.suffix(8))
        }

        // 3-Stage Delivery Ticks (`sent` -> `delivered` -> `read`)
        let rawStatus = dict.string("status").lowercased()
        let delivStatus: String = {
            if rawStatus == "read" || rawStatus == "seen" || dict.bool("is_read") || (dict["read_at"] != nil && !(dict["read_at"] is NSNull)) {
                return "read"
            }
            if rawStatus == "delivered" || dict.bool("is_delivered") || (dict["delivered_at"] != nil && !(dict["delivered_at"] is NSNull)) {
                return "delivered"
            }
            return "sent"
        }()

        let editedFlag = dict.bool("is_edited") || (dict["edited_at"] != nil && !(dict["edited_at"] is NSNull))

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

        let metaDict = dict.dict("meta") ?? dict.dict("location")
        let latVal: Double? = {
            if let m = metaDict, m["lat"] != nil || m["latitude"] != nil {
                let d = m.double("lat", fallback: m.double("latitude", fallback: .nan))
                if !d.isNaN && d != 0 { return d }
            }
            if dict["lat"] != nil || dict["latitude"] != nil {
                let d = dict.double("lat", fallback: dict.double("latitude", fallback: .nan))
                if !d.isNaN && d != 0 { return d }
            }
            return nil
        }()
        let lngVal: Double? = {
            if let m = metaDict, m["lng"] != nil || m["longitude"] != nil {
                let d = m.double("lng", fallback: m.double("longitude", fallback: .nan))
                if !d.isNaN && d != 0 { return d }
            }
            if dict["lng"] != nil || dict["longitude"] != nil {
                let d = dict.double("lng", fallback: dict.double("longitude", fallback: .nan))
                if !d.isNaN && d != 0 { return d }
            }
            return nil
        }()

        let durSecs = dict.int("duration", fallback: metaDict?.int("duration") ?? 0)
        let viewOnceFlag = dict.bool("is_view_once") || dict.bool("view_once")
        let viewOnceOpenedFlag = dict.bool("view_once_opened") || dict.bool("is_viewed") || (dict["viewed_at"] != nil && !(dict["viewed_at"] is NSNull))
        let localStarIds = Set(UserDefaults.standard.stringArray(forKey: "driver_starred_msg_keys") ?? [])
        let keyForStar = msgUuid.isEmpty ? "\(id)" : msgUuid
        let parsedPoll = DriverChatPollData.parse(dict: dict, type: type, body: body)

        return DriverChatMessageItem(
            id: id,
            uuid: msgUuid,
            senderId: senderId,
            senderName: senderName,
            body: body,
            type: type,
            mediaUrl: mediaUrl,
            time: rawTime,
            dateHeaderLabel: dateHeader,
            createdTimestamp: createdTs,
            isMe: isMeFlag,
            deliveryStatus: delivStatus,
            isEdited: editedFlag,
            reactions: parsedReactions,
            replyToSnippet: replySnippet,
            isStarred: dict.bool("is_starred") || localStarIds.contains(keyForStar),
            isViewOnce: viewOnceFlag,
            isViewOnceOpened: viewOnceOpenedFlag,
            latitude: latVal,
            longitude: lngVal,
            durationSeconds: durSecs,
            pollData: parsedPoll
        )
    }

    static func parseServerDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: trimmed) { return d }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: trimmed) { return d }

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(identifier: "Asia/Dubai") ?? .current
        for fmt in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm"] {
            df.dateFormat = fmt
            if let d = df.date(from: String(trimmed.prefix(19))) {
                return d
            }
        }
        return nil
    }

    static func formatDateHeader(_ date: Date?) -> String {
        guard let date else { return "Today" }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Dubai") ?? .current
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        let df = DateFormatter()
        df.dateFormat = "dd MMM yyyy"
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = cal.timeZone
        return df.string(from: date)
    }
}

enum DriverChatResolution {
    /// LOCK-140 Parity: Always resolves the Salon Expert (`target: "staff"`) thread for a job, never conflating `orderId` with `conversationId`, and NEVER hardcoding `isOnline: true`!
    static func resolveOrderConversation(orderId: Int, staffUserId: Int = 0, fallbackTitle: String, fallbackPhone: String = "") async -> DriverConversation {
        for endpoint in ["messenger/open-job", "v1/chat/conversations"] {
            if let res = try? await DriverAPIClient.shared.post(endpoint, body: [
                "order_id": orderId,
                "job_id": orderId,
                "booking_id": orderId,
                "target": "staff"
            ]) {
                let d = res.dict("conversation") ?? res.dict("data") ?? res
                let convId = d.int("id") > 0 ? d.int("id") : d.int("conversation_id")
                let uuid = d.string("uuid", fallback: d.string("conversation_uuid"))
                let resolvedPeerUid = d.dict("peer")?.int("id") ?? (staffUserId > 0 ? staffUserId : d.int("peer_id"))
                let peerOnline = d.bool("is_online") || (d.dict("peer")?.bool("is_online") ?? false)
                if convId > 0 || !uuid.isEmpty {
                    return DriverConversation(
                        id: convId > 0 ? "conv_\(convId)" : "uuid_\(uuid)",
                        conversationId: convId,
                        uuid: uuid.isEmpty ? "\(convId)" : uuid,
                        title: d.dict("peer")?.string("name", fallback: d.string("title", fallback: fallbackTitle)) ?? fallbackTitle,
                        subtitle: "Order #\(orderId) • Salon Expert",
                        avatar: d.string("avatar"),
                        time: "Now",
                        unread: 0,
                        isGroup: false,
                        isBroadcast: false,
                        isOnline: peerOnline,
                        peerPhone: fallbackPhone,
                        peerRole: "staff",
                        bookingId: orderId,
                        isPinned: false,
                        isMuted: false,
                        peerUserId: resolvedPeerUid
                    )
                }
            }
        }
        return DriverConversation(
            id: "order_\(orderId)",
            conversationId: 0,
            uuid: "",
            title: fallbackTitle,
            subtitle: "Order #\(orderId) • Salon Expert",
            avatar: "",
            time: "Now",
            unread: 0,
            isGroup: false,
            isBroadcast: false,
            isOnline: false,
            peerPhone: fallbackPhone,
            peerRole: "staff",
            bookingId: orderId,
            isPinned: false,
            isMuted: false,
            peerUserId: staffUserId
        )
    }

    static func resolveUserConversation(userId: Int, fallbackTitle: String, fallbackPhone: String = "", orderId: Int? = nil) async -> DriverConversation {
        for endpoint in ["messenger/open-user", "v1/chat/conversations"] {
            var body: [String: Any] = [
                "user_id": userId,
                "participant_id": userId,
                "recipient_id": userId
            ]
            if let oid = orderId, oid > 0 { body["order_id"] = oid }
            if let res = try? await DriverAPIClient.shared.post(endpoint, body: body) {
                let d = res.dict("conversation") ?? res.dict("data") ?? res
                let convId = d.int("id") > 0 ? d.int("id") : d.int("conversation_id")
                let uuid = d.string("uuid", fallback: d.string("conversation_uuid"))
                let resolvedPeerUid = d.dict("peer")?.int("id") ?? userId
                let peerOnline = d.bool("is_online") || (d.dict("peer")?.bool("is_online") ?? false)
                if convId > 0 || !uuid.isEmpty {
                    return DriverConversation(
                        id: convId > 0 ? "conv_\(convId)" : "uuid_\(uuid)",
                        conversationId: convId,
                        uuid: uuid.isEmpty ? "\(convId)" : uuid,
                        title: d.dict("peer")?.string("name", fallback: d.string("title", fallback: fallbackTitle)) ?? fallbackTitle,
                        subtitle: "Salon Expert",
                        avatar: d.string("avatar"),
                        time: "Now",
                        unread: 0,
                        isGroup: false,
                        isBroadcast: false,
                        isOnline: peerOnline,
                        peerPhone: fallbackPhone,
                        peerRole: "staff",
                        bookingId: orderId ?? 0,
                        isPinned: false,
                        isMuted: false,
                        peerUserId: resolvedPeerUid
                    )
                }
            }
        }
        return DriverConversation(
            id: "user_\(userId)",
            conversationId: 0,
            uuid: "",
            title: fallbackTitle,
            subtitle: "Salon Expert",
            avatar: "",
            time: "Now",
            unread: 0,
            isGroup: false,
            isBroadcast: false,
            isOnline: false,
            peerPhone: fallbackPhone,
            peerRole: "staff",
            bookingId: orderId ?? 0,
            isPinned: false,
            isMuted: false,
            peerUserId: userId
        )
    }

    static func resolveWholesaleShipmentConversation(shipmentId: Int, fallbackTitle: String) async -> DriverConversation {
        for endpoint in ["messenger/open-job", "v1/chat/conversations"] {
            if let res = try? await DriverAPIClient.shared.post(endpoint, body: [
                "shipment_id": shipmentId,
                "b2b_shipment_id": shipmentId,
                "type": "wholesale_support",
                "target": "dispatch"
            ]) {
                let d = res.dict("conversation") ?? res.dict("data") ?? res
                let convId = d.int("id") > 0 ? d.int("id") : d.int("conversation_id")
                let uuid = d.string("uuid", fallback: d.string("conversation_uuid"))
                let resolvedPeerUid = d.dict("peer")?.int("id") ?? d.int("peer_id")
                let peerOnline = d.bool("is_online") || (d.dict("peer")?.bool("is_online") ?? false)
                if convId > 0 || !uuid.isEmpty {
                    return DriverConversation(
                        id: convId > 0 ? "conv_\(convId)" : "uuid_\(uuid)",
                        conversationId: convId,
                        uuid: uuid.isEmpty ? "\(convId)" : uuid,
                        title: d.dict("peer")?.string("name", fallback: d.string("title", fallback: fallbackTitle)) ?? fallbackTitle,
                        subtitle: "Wholesale Shipment #\(shipmentId)",
                        avatar: d.string("avatar"),
                        time: "Now",
                        unread: 0,
                        isGroup: false,
                        isBroadcast: false,
                        isOnline: peerOnline,
                        peerPhone: "",
                        peerRole: "dispatch",
                        bookingId: 0,
                        isPinned: false,
                        isMuted: false,
                        peerUserId: resolvedPeerUid
                    )
                }
            }
        }
        return DriverConversation(
            id: "shipment_\(shipmentId)",
            conversationId: 0,
            uuid: "",
            title: fallbackTitle,
            subtitle: "Wholesale Shipment #\(shipmentId)",
            avatar: "",
            time: "Now",
            unread: 0,
            isGroup: false,
            isBroadcast: false,
            isOnline: false,
            peerPhone: "",
            peerRole: "dispatch",
            bookingId: 0,
            isPinned: false,
            isMuted: false,
            peerUserId: 0
        )
    }

    /// Directly invokes `DriverVoipCallManager.shared.startOutgoingCall` (Zero Ghost Calls, Zero Customer Access!)
    @MainActor
    static func startExpertInAppCall(orderId: Int, staffUserId: Int = 0, staffName: String = "Salon Specialist", staffAvatar: String = "") async -> String {
        await DriverVoipCallManager.shared.startOutgoingCall(
            peerUserId: staffUserId,
            peerName: staffName,
            peerAvatar: staffAvatar,
            orderId: orderId,
            isVideo: false
        )
        return "Calling \(staffName)…"
    }
}

// MARK: - Incoming Call Watcher Compatibility Bridge (All VoIP/CallKit handled by `DriverVoipCallManager`)
struct DriverIncomingCallPayload: Identifiable, Equatable {
    let id: String
    let conversationUuid: String
    let callerName: String
    let callerAvatar: String
    let isVideo: Bool
}

@MainActor
final class DriverIncomingCallWatcher: ObservableObject {
    static let shared = DriverIncomingCallWatcher()

    @Published var incomingCall: DriverIncomingCallPayload?
    @Published var acceptedCall: DriverIncomingCallPayload?

    func startWatchingIfNeeded() {
        DriverVoipCallManager.shared.startWatchingIfNeeded()
    }

    func stopWatching() {
        DriverSynthesizedRingtone.shared.stopRinging()
        incomingCall = nil
        acceptedCall = nil
    }
}

// MARK: - Real AAC `.m4a` Voice Note Recorder (`AVAudioRecorder` + Live 16-Bar Metering + Slide-Cancel / Lock)

@MainActor
final class DriverVoiceNoteRecorder: NSObject, ObservableObject, AVAudioRecorderDelegate {
    @Published var isRecording: Bool = false
    @Published var isLocked: Bool = false
    @Published var isPaused: Bool = false
    @Published var durationSeconds: Int = 0
    @Published var dragOffsetX: CGFloat = 0
    @Published var dragOffsetY: CGFloat = 0
    @Published var waveformBars: [CGFloat] = Array(repeating: 6.0, count: 16)
    @Published var permissionError: String? = nil

    private var audioRecorder: AVAudioRecorder?
    private var recordingFileURL: URL?
    private var meterTask: Task<Void, Never>?
    private var tickCounter: Int = 0

    func requestPermissionAndStart() async -> Bool {
        permissionError = nil
        let granted: Bool
        if #available(iOS 17.0, *) {
            granted = await AVAudioApplication.requestRecordPermission()
        } else {
            granted = await withCheckedContinuation { continuation in
                AVAudioSession.sharedInstance().requestRecordPermission { ok in
                    continuation.resume(returning: ok)
                }
            }
        }
        guard granted else {
            permissionError = "Microphone permission is required to record voice notes."
            return false
        }

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            permissionError = "Unable to activate microphone audio session."
            return false
        }

        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("driver_vn_\(Int(Date().timeIntervalSince1970))_\(UUID().uuidString.prefix(6)).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44_100.0,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
            AVEncoderBitRateKey: 64_000
        ]

        do {
            let recorder = try AVAudioRecorder(url: fileURL, settings: settings)
            recorder.delegate = self
            recorder.isMeteringEnabled = true
            guard recorder.prepareToRecord(), recorder.record() else {
                permissionError = "Could not start voice recording."
                return false
            }
            self.audioRecorder = recorder
            self.recordingFileURL = fileURL
            self.isRecording = true
            self.isLocked = false
            self.isPaused = false
            self.durationSeconds = 0
            self.dragOffsetX = 0
            self.dragOffsetY = 0
            self.tickCounter = 0
            self.waveformBars = Array(repeating: 6.0, count: 16)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            startMeteringLoop()
            return true
        } catch {
            permissionError = "Failed to initialize voice note recorder."
            return false
        }
    }

    private func startMeteringLoop() {
        meterTask?.cancel()
        meterTask = Task { @MainActor [weak self] in
            while let self, self.isRecording, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard self.isRecording else { break }
                if !self.isPaused, let rec = self.audioRecorder {
                    rec.updateMeters()
                    let power = rec.averagePower(forChannel: 0) // -160 ... 0 dB
                    let normalized = max(0.08, min(1.0, CGFloat((power + 52.0) / 52.0)))
                    let barHeight = 5.0 + normalized * 20.0
                    var next = self.waveformBars
                    if !next.isEmpty { next.removeFirst() }
                    next.append(barHeight)
                    self.waveformBars = next
                    self.tickCounter += 1
                    if self.tickCounter % 10 == 0 {
                        self.durationSeconds = max(self.durationSeconds + 1, Int(rec.currentTime.rounded()))
                    }
                }
            }
        }
    }

    func togglePauseResume() {
        guard isRecording, let rec = audioRecorder else { return }
        if isPaused {
            rec.record()
            isPaused = false
        } else {
            rec.pause()
            isPaused = true
        }
    }

    func cancelRecording() {
        meterTask?.cancel()
        meterTask = nil
        audioRecorder?.stop()
        audioRecorder = nil
        if let url = recordingFileURL {
            try? FileManager.default.removeItem(at: url)
        }
        recordingFileURL = nil
        isRecording = false
        isLocked = false
        isPaused = false
        durationSeconds = 0
        dragOffsetX = 0
        dragOffsetY = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func finishRecording() -> (url: URL, data: Data, duration: Int)? {
        meterTask?.cancel()
        meterTask = nil
        let finalDuration = max(1, durationSeconds)
        audioRecorder?.stop()
        audioRecorder = nil
        isRecording = false
        isLocked = false
        isPaused = false
        durationSeconds = 0
        dragOffsetX = 0
        dragOffsetY = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)

        guard let url = recordingFileURL else { return nil }
        recordingFileURL = nil
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        try? FileManager.default.removeItem(at: url)
        return (url, data, finalDuration)
    }
}

// MARK: - Real Inline Voice Note Player (`AVAudioPlayer` + `1x/1.5x/2x` Rate + Proximity Earpiece Routing)

@MainActor
final class DriverVoiceNotePlayerController: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var isPlaying: Bool = false
    @Published var isLoading: Bool = false
    @Published var progress: Double = 0.0
    @Published var playbackRate: Float = 1.0
    @Published var currentTimeSeconds: Int = 0
    @Published var totalDurationSeconds: Int = 0

    private var player: AVAudioPlayer?
    private var progressTask: Task<Void, Never>?
    private var proximityObserver: NSObjectProtocol?
    private var didAckPlayed: Bool = false

    func togglePlay(mediaUrl: String, fallbackDuration: Int, messageActionKey: String) {
        if isPlaying {
            pause()
            return
        }
        if let existing = player {
            configureAudioRoute(useEarpiece: UIDevice.current.proximityState)
            existing.enableRate = true
            existing.rate = playbackRate
            existing.play()
            isPlaying = true
            enableProximityMonitoring(true)
            startProgressLoop()
            return
        }
        Task {
            await loadAndPlay(mediaUrl: mediaUrl, fallbackDuration: fallbackDuration, messageActionKey: messageActionKey)
        }
    }

    func cycleSpeed() {
        let nextRate: Float
        if playbackRate < 1.25 {
            nextRate = 1.5
        } else if playbackRate < 1.75 {
            nextRate = 2.0
        } else {
            nextRate = 1.0
        }
        playbackRate = nextRate
        if let player {
            player.enableRate = true
            player.rate = nextRate
        }
    }

    func pause() {
        player?.pause()
        isPlaying = false
        progressTask?.cancel()
        progressTask = nil
        enableProximityMonitoring(false)
    }

    func stopAndCleanup() {
        player?.stop()
        player = nil
        isPlaying = false
        progress = 0
        currentTimeSeconds = 0
        progressTask?.cancel()
        progressTask = nil
        enableProximityMonitoring(false)
    }

    private func loadAndPlay(mediaUrl: String, fallbackDuration: Int, messageActionKey: String) async {
        guard let remoteURL = DriverMediaURL.resolve(mediaUrl) else { return }
        isLoading = true
        defer { isLoading = false }

        let baseCacheDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let cacheDir = baseCacheDir
            .appendingPathComponent("DriverVoiceNotes", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        let digest = SHA256.hash(data: Data(remoteURL.absoluteString.utf8))
            .compactMap { String(format: "%02x", $0) }
            .joined()
        let ext = remoteURL.pathExtension.isEmpty ? "m4a" : remoteURL.pathExtension
        let localFileURL = cacheDir.appendingPathComponent("\(digest.prefix(32)).\(ext)")

        if !FileManager.default.fileExists(atPath: localFileURL.path) {
            var req = URLRequest(url: remoteURL)
            let token = DriverSessionStore.shared.token
            let isHttps = remoteURL.scheme?.lowercased() == "https"
            let host = remoteURL.host?.lowercased() ?? ""
            let isLipslayHost = host == "lipslay.ae"
                || host.hasSuffix(".lipslay.ae")
                || host == "lipslay.com"
                || host.hasSuffix(".lipslay.com")
            if !token.isEmpty && isHttps && isLipslayHost {
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               (resp as? HTTPURLResponse)?.statusCode ?? 200 < 400,
               !data.isEmpty {
                try? data.write(to: localFileURL, options: .atomic)
            }
        }

        guard FileManager.default.fileExists(atPath: localFileURL.path) else { return }

        do {
            configureAudioRoute(useEarpiece: false)
            let avPlayer = try AVAudioPlayer(contentsOf: localFileURL)
            avPlayer.delegate = self
            avPlayer.enableRate = true
            avPlayer.rate = playbackRate
            avPlayer.prepareToPlay()
            totalDurationSeconds = max(1, Int(avPlayer.duration.rounded()), fallbackDuration)
            self.player = avPlayer
            avPlayer.play()
            isPlaying = true
            enableProximityMonitoring(true)
            startProgressLoop()

            if !didAckPlayed && !messageActionKey.isEmpty {
                didAckPlayed = true
                Task {
                    _ = try? await DriverAPIClient.shared.post("messenger/messages/\(messageActionKey)/played")
                }
            }
        } catch {
            isPlaying = false
        }
    }

    private func startProgressLoop() {
        progressTask?.cancel()
        progressTask = Task { @MainActor [weak self] in
            while let self, self.isPlaying, !Task.isCancelled {
                if let p = self.player {
                    let dur = max(0.1, p.duration)
                    self.progress = min(1.0, max(0.0, p.currentTime / dur))
                    self.currentTimeSeconds = Int(p.currentTime.rounded())
                    if !p.isPlaying {
                        self.isPlaying = false
                        self.progress = 0
                        self.currentTimeSeconds = 0
                        self.enableProximityMonitoring(false)
                        break
                    }
                }
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
        }
    }

    private func configureAudioRoute(useEarpiece: Bool) {
        let session = AVAudioSession.sharedInstance()
        if useEarpiece {
            try? session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP])
            try? session.overrideOutputAudioPort(.none)
        } else {
            try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP])
            try? session.overrideOutputAudioPort(.speaker)
        }
        try? session.setActive(true, options: .notifyOthersOnDeactivation)
    }

    private func enableProximityMonitoring(_ enabled: Bool) {
        UIDevice.current.isProximityMonitoringEnabled = enabled
        if enabled {
            if proximityObserver == nil {
                proximityObserver = NotificationCenter.default.addObserver(
                    forName: UIDevice.proximityStateDidChangeNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor in
                        guard let self, self.isPlaying else { return }
                        self.configureAudioRoute(useEarpiece: UIDevice.current.proximityState)
                    }
                }
            }
        } else {
            if let obs = proximityObserver {
                NotificationCenter.default.removeObserver(obs)
                proximityObserver = nil
            }
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            self?.isPlaying = false
            self?.progress = 0
            self?.currentTimeSeconds = 0
            self?.enableProximityMonitoring(false)
        }
    }
}

struct DriverInlineVoiceNoteBubble: View {
    let message: DriverChatMessageItem
    @StateObject private var controller = DriverVoiceNotePlayerController()

    private var formattedDuration: String {
        let secs = controller.isPlaying || controller.currentTimeSeconds > 0
            ? controller.currentTimeSeconds
            : max(controller.totalDurationSeconds, message.durationSeconds)
        return String(format: "%d:%02d", secs / 60, secs % 60)
    }

    private var rateLabel: String {
        if controller.playbackRate >= 1.9 { return "2x" }
        if controller.playbackRate >= 1.4 { return "1.5x" }
        return "1x"
    }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                controller.togglePlay(
                    mediaUrl: message.mediaUrl,
                    fallbackDuration: message.durationSeconds,
                    messageActionKey: message.actionKey
                )
            } label: {
                ZStack {
                    Circle()
                        .fill(message.isMe ? Color.white.opacity(0.22) : DriverTheme.teal)
                        .frame(width: 38, height: 38)
                    if controller.isLoading {
                        ProgressView().tint(.white).scaleEffect(0.8)
                    } else {
                        Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(message.mediaUrl.isEmpty)

            VStack(alignment: .leading, spacing: 5) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        HStack(spacing: 2.5) {
                            ForEach(0..<20, id: \.self) { idx in
                                let sampleHeight = CGFloat(6 + ((idx * 11 + max(1, message.id % 13)) % 14))
                                let barFraction = Double(idx) / 20.0
                                let filled = barFraction <= controller.progress
                                RoundedRectangle(cornerRadius: 1.5)
                                    .fill(filled ? (message.isMe ? Color.white : DriverTheme.ink) : (message.isMe ? Color.white.opacity(0.38) : DriverTheme.ink.opacity(0.28)))
                                    .frame(width: 3, height: sampleHeight)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                    .frame(width: geo.size.width, height: 22)
                }
                .frame(width: 122, height: 22)

                HStack(spacing: 6) {
                    Image(systemName: "waveform")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(message.isMe ? .white.opacity(0.85) : DriverTheme.ink.opacity(0.75))
                    Text(message.mediaUrl.isEmpty ? message.body : formattedDuration)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(message.isMe ? .white.opacity(0.9) : DriverTheme.ink.opacity(0.9))
                        .lineLimit(1)
                }
            }

            Button {
                controller.cycleSpeed()
            } label: {
                Text(rateLabel)
                    .font(.system(size: 10.5, weight: .heavy))
                    .foregroundStyle(message.isMe ? .white : DriverTheme.ink)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(message.isMe ? Color.black.opacity(0.26) : DriverTheme.surface)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: 265, alignment: .leading)
        .background(message.isMe ? DriverTheme.teal : DriverTheme.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .onDisappear {
            controller.stopAndCleanup()
        }
    }
}

// MARK: - Inline Video Bubble (`AVPlayer` Preview — Never Passes `.mp4`/`.mov` to `AsyncImage`!)

struct DriverInlineVideoBubble: View {
    let url: URL
    let caption: String
    let onExpandLightbox: () -> Void
    @State private var player: AVPlayer?
    @State private var isPlayingInline = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ZStack {
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color.black)
                if let player {
                    VideoPlayer(player: player)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(.white)
                        Text("Tap to Play Video")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        let av = AVPlayer(url: url)
                        player = av
                        isPlayingInline = true
                        av.play()
                    }
                }
            }
            .frame(width: 225, height: 175)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(DriverTheme.border, lineWidth: 1))

            Button(action: {
                player?.pause()
                isPlayingInline = false
                onExpandLightbox()
            }) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(7)
                    .background(Color.black.opacity(0.6))
                    .clipShape(Circle())
            }
            .padding(8)
        }
        .onDisappear {
            player?.pause()
            player = nil
            isPlayingInline = false
        }
    }
}

// MARK: - Live Location Pin Bubble (`type == "location"`)

struct DriverLocationPinBubble: View {
    let message: DriverChatMessageItem

    private var resolvedCoords: (lat: Double, lng: Double)? {
        if let lat = message.latitude, let lng = message.longitude {
            return (lat, lng)
        }
        return DriverGoogleMapURLParser.extractCoordinates(from: message.body)
    }

    var body: some View {
        Button {
            if let coords = resolvedCoords {
                let googleUrl = URL(string: "comgooglemaps://?q=\(coords.lat),\(coords.lng)")
                let appleUrl = URL(string: "https://maps.apple.com/?ll=\(coords.lat),\(coords.lng)&q=Shared+Location")
                if let g = googleUrl, UIApplication.shared.canOpenURL(g) {
                    UIApplication.shared.open(g)
                } else if let a = appleUrl {
                    UIApplication.shared.open(a)
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ZStack {
                        Circle()
                            .fill(DriverTheme.emerald.opacity(0.2))
                            .frame(width: 34, height: 34)
                        Image(systemName: "location.fill")
                            .foregroundStyle(DriverTheme.emerald)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Live Dispatch Location")
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(message.isMe ? .white : DriverTheme.ink)
                        if let c = resolvedCoords {
                            Text(String(format: "%.5f, %.5f", c.lat, c.lng))
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(message.isMe ? .white.opacity(0.8) : DriverTheme.textMuted)
                        } else {
                            Text("Tap to open route pin")
                                .font(.system(size: 10.5))
                                .foregroundStyle(message.isMe ? .white.opacity(0.8) : DriverTheme.textMuted)
                        }
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right.square.fill")
                        .foregroundStyle(message.isMe ? .white : DriverTheme.teal)
                }
                Text("Open in Maps")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(message.isMe ? .white : DriverTheme.ink)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(message.isMe ? Color.black.opacity(0.24) : DriverTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .padding(12)
            .frame(maxWidth: 245, alignment: .leading)
            .background(message.isMe ? DriverTheme.teal : DriverTheme.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Progressive Contact Sync + Instant Local `CNContactStore` Loader (`LOCK-140` / `LOCK-145`)

enum DriverContactSyncService {
    static let consentPolicyVersion = "v2_two_step_affirmative"
    static let maxAutoSoftPrompts = DriverContactAutoObserver.maxAutoSoftPrompts

    static var hasAffirmativeConsent: Bool {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        return status == .authorized
            || status.rawValue == 4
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
        let snoozeMs = Double((Date().timeIntervalSince1970 + 86_400 * 3) * 1000)
        ud.set(snoozeMs, forKey: "allow_access_sheet_snoozed_until")
        let nextCount = ud.integer(forKey: "contacts_soft_disclosure_dismiss_count") + 1
        ud.set(nextCount, forKey: "contacts_soft_disclosure_dismiss_count")
    }

    static func requestAccessAfterConsent() async -> Bool {
        recordAffirmativeConsent()
        let store = CNContactStore()
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .authorized { return true }
        if status == .notDetermined {
            return (try? await store.requestAccess(for: .contacts)) ?? false
        }
        return false
    }

    private static let blockedRoles: Set<String> = [
        "customer", "client", "user", "buyer", "member", "vip member", "vip_member", "guest"
    ]

    /// Immediately reads local device phonebook contacts so UI renders instantaneously before network sync finishes.
    static func loadLocalDeviceContactsImmediately() async -> [[String: String]] {
        let store = CNContactStore()
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .notDetermined {
            guard hasAffirmativeConsent else { return [] }
            let granted = (try? await store.requestAccess(for: .contacts)) ?? false
            if !granted { return [] }
        } else if status != .authorized {
            return []
        }

        return await Task.detached(priority: .userInitiated) {
            let localStore = CNContactStore()
            let keys: [CNKeyDescriptor] = [
                CNContactGivenNameKey as CNKeyDescriptor,
                CNContactFamilyNameKey as CNKeyDescriptor,
                CNContactPhoneNumbersKey as CNKeyDescriptor
            ]
            let request = CNContactFetchRequest(keysToFetch: keys)
            var rawContacts: [[String: String]] = []
            var seenDigits = Set<String>()

            try? localStore.enumerateContacts(with: request) { contact, _ in
                let fullName = "\(contact.givenName) \(contact.familyName)".trimmingCharacters(in: .whitespacesAndNewlines)
                for num in contact.phoneNumbers {
                    let phone = num.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    let digits = phone.filter { $0.isNumber }
                    guard digits.count >= 7 else { continue }
                    let dedupKey = digits.count >= 9 ? String(digits.suffix(9)) : digits
                    guard !seenDigits.contains(dedupKey) else { continue }
                    seenDigits.insert(dedupKey)
                    rawContacts.append([
                        "name": fullName.isEmpty ? phone : fullName,
                        "phone": phone
                    ])
                }
            }
            return rawContacts
        }.value
    }

    static func syncDeviceContactsIfPermitted(preloadedLocal: [[String: String]]? = nil) async -> [[String: Any]] {
        let rawContacts: [[String: String]]
        if let preloadedLocal {
            rawContacts = preloadedLocal
        } else {
            rawContacts = await loadLocalDeviceContactsImmediately()
        }
        guard !rawContacts.isEmpty else { return [] }

        var matchedDirectory: [[String: Any]] = []
        let batchSize = 200
        var startIndex = 0
        while startIndex < rawContacts.count {
            let endIndex = min(startIndex + batchSize, rawContacts.count)
            let chunk = Array(rawContacts[startIndex..<endIndex])
            if let res = try? await DriverAPIClient.shared.post("v1/messenger/contacts/sync", body: [
                "app_type": "driver",
                "app_source": "driver_app",
                "contacts": chunk
            ]) {
                let matches = res.dictArray("matches").isEmpty ? res.dictArray("data") : res.dictArray("matches")
                matchedDirectory.append(contentsOf: matches)
            }
            startIndex = endIndex
        }
        return matchedDirectory.filter { item in
            let role = item.string("role").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            return !blockedRoles.contains(role)
        }
    }
}

// MARK: - Starred Messages View (`GET /messenger/starred` + Local Starred Cache)

struct DriverStarredMessageItem: Identifiable, Hashable, Sendable {
    var id: String { messageUuid }
    let messageUuid: String
    let type: String
    let body: String
    let mediaUrl: String
    let createdAt: String
    let starredAt: String
    let conversationUuid: String
    let conversationTitle: String

    var displayTitle: String {
        let trimmed = conversationTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Salon Expert / Dispatch" : trimmed
    }

    var displayBody: String {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        if !mediaUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Media attachment"
        }
        let lowerType = type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !lowerType.isEmpty && lowerType != "text" {
            return "Media attachment"
        }
        return ""
    }

    var formattedDate: String {
        let raw = !createdAt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? createdAt
            : starredAt
        guard !raw.isEmpty else { return "" }
        if let date = DriverChatMessageItem.parseServerDate(raw) {
            var cal = Calendar(identifier: .gregorian)
            let tz = TimeZone(identifier: "Asia/Dubai") ?? .current
            cal.timeZone = tz
            let tf = DateFormatter()
            tf.locale = Locale(identifier: "en_US_POSIX")
            tf.timeZone = tz
            if cal.isDateInToday(date) {
                tf.dateFormat = "HH:mm"
                return tf.string(from: date)
            }
            if cal.isDateInYesterday(date) {
                tf.dateFormat = "HH:mm"
                return "Yesterday, \(tf.string(from: date))"
            }
            tf.dateFormat = "dd MMM, HH:mm"
            return tf.string(from: date)
        }
        if raw.count > 16 {
            return String(raw.prefix(16)).replacingOccurrences(of: "T", with: " ")
        }
        return raw
    }

    static func parse(_ dict: [String: Any]) -> DriverStarredMessageItem? {
        let msgUuid = dict.string("message_uuid", fallback: dict.string("key"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !msgUuid.isEmpty else { return nil }

        let type = dict.string("type", fallback: "text")
        let body = dict.string("body")
        let mediaUrl = dict.string("media_url")
        let createdAt = dict.string("created_at", fallback: dict.string("time"))
        let starredAt = dict.string("starred_at")
        let convUuid = dict.string("conversation_uuid")
        let convTitle = dict.string("conversation_title")

        return DriverStarredMessageItem(
            messageUuid: msgUuid,
            type: type,
            body: body,
            mediaUrl: mediaUrl,
            createdAt: createdAt,
            starredAt: starredAt,
            conversationUuid: convUuid,
            conversationTitle: convTitle
        )
    }
}

struct DriverStarredMessagesSheet: View {
    var onOpenConversation: ((_ conversationUuid: String, _ conversationTitle: String) -> Void)? = nil
    var onUnstarred: ((_ messageUuid: String) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var items: [DriverStarredMessageItem] = []
    @State private var isLoading = true
    @State private var isRefreshing = false
    @State private var errorMessage: String? = nil
    @State private var unstarringIds: Set<String> = []

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let err = errorMessage, !items.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(DriverPalette.danger)
                        Text(err)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(DriverPalette.danger)
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        Button("Retry") {
                            Task { await loadStarredMessages(showSpinner: false) }
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(DriverTheme.teal)
                        Button {
                            errorMessage = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(DriverTheme.textMuted)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(DriverPalette.danger.opacity(0.12))
                }

                Group {
                    if isLoading {
                        VStack(spacing: 12) {
                            ProgressView().tint(DriverTheme.teal)
                            Text("Loading starred messages…")
                                .font(.caption)
                                .foregroundStyle(DriverTheme.textMuted)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if items.isEmpty, let err = errorMessage {
                        VStack(spacing: 12) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 36))
                                .foregroundStyle(DriverPalette.danger)
                            Text("Could not load starred messages")
                                .font(.headline.weight(.bold))
                                .foregroundStyle(DriverTheme.ink)
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(DriverTheme.textMuted)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 32)
                            Button {
                                Task { await loadStarredMessages(showSpinner: true) }
                            } label: {
                                Label("Retry", systemImage: "arrow.clockwise")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 10)
                                    .background(DriverTheme.teal)
                                    .clipShape(Capsule())
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if items.isEmpty {
                        VStack(spacing: 14) {
                            ZStack {
                                Circle()
                                    .fill(DriverPalette.amber.opacity(0.14))
                                    .frame(width: 64, height: 64)
                                Image(systemName: "star.fill")
                                    .font(.system(size: 28))
                                    .foregroundStyle(DriverPalette.amber)
                            }
                            Text("No starred messages yet")
                                .font(.headline.weight(.bold))
                                .foregroundStyle(DriverTheme.ink)
                            Text("Long-press any message in a chat and tap Star Message to bookmark it here.")
                                .font(.caption)
                                .foregroundStyle(DriverTheme.textMuted)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 36)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(items) { item in
                                    starredRow(item)
                                    Divider()
                                        .overlay(DriverTheme.border.opacity(0.5))
                                }
                            }
                        }
                        .refreshable {
                            await loadStarredMessages(showSpinner: false)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DriverTheme.background.ignoresSafeArea())
            .navigationTitle("Starred Messages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(DriverTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if isRefreshing && !isLoading {
                        ProgressView()
                            .controlSize(.small)
                            .tint(DriverTheme.teal)
                    } else {
                        Button {
                            Task { await loadStarredMessages(showSpinner: items.isEmpty) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .foregroundStyle(DriverTheme.ink)
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                await loadStarredMessages(showSpinner: true)
            }
        }
    }

    private func starredRow(_ item: DriverStarredMessageItem) -> some View {
        let isUnstarring = unstarringIds.contains(item.messageUuid)
        let showMediaIcon = !item.mediaUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && item.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    openThread(for: item)
                } label: {
                    HStack(spacing: 10) {
                        DriverAvatarView(url: nil, name: item.displayTitle, size: 36)
                        Text(item.displayTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(DriverTheme.ink)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if !item.formattedDate.isEmpty {
                            Text(item.formattedDate)
                                .font(.caption2)
                                .foregroundStyle(DriverTheme.textMuted)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    Task { await unstarMessage(item) }
                } label: {
                    Group {
                        if isUnstarring {
                            ProgressView()
                                .controlSize(.small)
                                .tint(DriverTheme.gold)
                        } else {
                            Image(systemName: "star.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(DriverTheme.gold)
                        }
                    }
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isUnstarring)
                .accessibilityLabel("Unstar message")
            }

            Button {
                openThread(for: item)
            } label: {
                HStack(spacing: 8) {
                    if showMediaIcon {
                        Image(systemName: "paperclip")
                            .font(.caption)
                            .foregroundStyle(DriverTheme.textMuted)
                    }
                    Text(item.displayBody)
                        .font(.subheadline)
                        .foregroundStyle(DriverTheme.ink)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)
                .background(DriverTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(DriverTheme.surface)
    }

    private func openThread(for item: DriverStarredMessageItem) {
        let convUuid = item.conversationUuid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !convUuid.isEmpty else {
            errorMessage = "Conversation reference is unavailable for this message."
            return
        }
        onOpenConversation?(convUuid, item.displayTitle)
    }

    private func loadLocalStarredPayloads() -> [DriverStarredMessageItem] {
        guard let localData = UserDefaults.standard.data(forKey: "driver_starred_msg_payloads"),
              let localArr = (try? JSONSerialization.jsonObject(with: localData)) as? [[String: Any]] else {
            return []
        }
        var seen = Set<String>()
        var parsed: [DriverStarredMessageItem] = []
        for dict in localArr {
            if let item = DriverStarredMessageItem.parse(dict), !seen.contains(item.messageUuid) {
                seen.insert(item.messageUuid)
                parsed.append(item)
            }
        }
        return parsed
    }

    private func loadStarredMessages(showSpinner: Bool) async {
        let localItems = loadLocalStarredPayloads()
        if !localItems.isEmpty && items.isEmpty {
            items = localItems
            isLoading = false
        } else if showSpinner && items.isEmpty {
            isLoading = true
        }
        isRefreshing = true
        errorMessage = nil
        defer {
            isLoading = false
            isRefreshing = false
        }

        do {
            let res = try await DriverAPIClient.shared.get("messenger/starred")
            if res["ok"] != nil && !res.bool("ok", fallback: true) {
                throw DriverApiError.message(
                    res.string("message", fallback: "Failed to load starred messages."),
                    422
                )
            }

            let rawServerItems: [[String: Any]]
            if res["items"] != nil {
                rawServerItems = res.dictArray("items")
            } else if !res.dictArray("messages").isEmpty {
                rawServerItems = res.dictArray("messages")
            } else if !res.dictArray("starred").isEmpty {
                rawServerItems = res.dictArray("starred")
            } else {
                rawServerItems = res.dictArray("data")
            }

            var byUuid: [String: DriverStarredMessageItem] = [:]
            var orderedKeys: [String] = []
            for raw in rawServerItems {
                if let srv = DriverStarredMessageItem.parse(raw) {
                    if byUuid[srv.messageUuid] == nil {
                        orderedKeys.append(srv.messageUuid)
                    }
                    byUuid[srv.messageUuid] = srv
                }
            }
            for loc in localItems where byUuid[loc.messageUuid] == nil {
                orderedKeys.append(loc.messageUuid)
                byUuid[loc.messageUuid] = loc
            }
            items = orderedKeys.compactMap { byUuid[$0] }
        } catch {
            errorMessage = error.localizedDescription.isEmpty
                ? "Could not load starred messages. Please try again."
                : error.localizedDescription
        }
    }

    private func unstarMessage(_ item: DriverStarredMessageItem) async {
        guard !unstarringIds.contains(item.messageUuid) else { return }
        unstarringIds.insert(item.messageUuid)
        defer { unstarringIds.remove(item.messageUuid) }
        errorMessage = nil

        var succeeded = false
        var lastError: Error?

        do {
            let res = try await DriverAPIClient.shared.post(
                "v1/messenger/messages/\(item.messageUuid)/star",
                body: ["starred": false]
            )
            if res["ok"] != nil && !res.bool("ok", fallback: true) {
                lastError = DriverApiError.message(
                    res.string("message", fallback: "Could not unstar message."),
                    422
                )
            } else {
                succeeded = true
            }
        } catch {
            lastError = error
        }

        if !succeeded, !item.conversationUuid.isEmpty {
            do {
                let res = try await DriverAPIClient.shared.post(
                    "messenger/conversations/\(item.conversationUuid)/messages/\(item.messageUuid)/star",
                    body: ["starred": false]
                )
                if res["ok"] != nil && !res.bool("ok", fallback: true) {
                    lastError = DriverApiError.message(
                        res.string("message", fallback: "Could not unstar message."),
                        422
                    )
                } else {
                    succeeded = true
                }
            } catch {
                lastError = error
            }
        }

        guard succeeded else {
            errorMessage = lastError?.localizedDescription ?? "Could not unstar message. Please try again."
            return
        }

        items.removeAll { $0.messageUuid == item.messageUuid }

        var localKeys = Set(UserDefaults.standard.stringArray(forKey: "driver_starred_msg_keys") ?? [])
        localKeys.remove(item.messageUuid)
        UserDefaults.standard.set(Array(localKeys), forKey: "driver_starred_msg_keys")

        if let existingData = UserDefaults.standard.data(forKey: "driver_starred_msg_payloads"),
           var arr = (try? JSONSerialization.jsonObject(with: existingData)) as? [[String: Any]] {
            arr.removeAll {
                ($0["message_uuid"] as? String) == item.messageUuid ||
                ($0["key"] as? String) == item.messageUuid
            }
            if let encoded = try? JSONSerialization.data(withJSONObject: arr) {
                UserDefaults.standard.set(encoded, forKey: "driver_starred_msg_payloads")
            }
        }

        onUnstarred?(item.messageUuid)
    }
}

// MARK: - Main Driver Chat Inbox View (LOCK-141..LOCK-171)

struct DriverChatView: View {
    private var auth: DriverAuthStore { .shared }
    @ObservedObject private var session = DriverSessionStore.shared
    @State private var conversations: [DriverConversation] = []
    @State private var stories: [[String: Any]] = []
    @State private var viewedStoryIds: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "driver_viewed_story_ids") ?? [])
    @State private var ackedDeliveredUuids: Set<String> = []
    @State private var searchText = ""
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
    @State private var showContactsDeniedSettingsAlert = false
    @State private var didScheduleAutoContactsDisclosure = false
    @State private var disclosureHandledAction = false
    @State private var activeStoryItem: [String: Any]? = nil
    @State private var storyProfileUserId: Int = 0
    @State private var storyProfileName: String = ""
    @State private var storyProfileAvatar: String = ""
    @State private var showStoryProfileSheet = false
    @State private var lightboxItem: DriverLightboxItem? = nil
    @State private var archivedIds: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "archived_conv_ids") ?? [])
    @State private var blockedIds: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "driver_blocked_conv_ids") ?? [])
    @State private var lockedIds: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "driver_locked_chat_ids") ?? [])
    @State private var isVaultUnlocked = false
    @State private var showVaultPinSheet = false
    @State private var isSelectionMode = false
    @State private var selectedConvUuids: Set<String> = []
    @State private var activeConversation: DriverConversation?
    @State private var pendingClearOrDeleteConv: DriverConversation? = nil
    @State private var reportingConv: DriverConversation? = nil
    @State private var moderationBanner: String? = nil

    private let filters = ["All", "Unread", "Dispatch", "Direct", "Groups", "Pinned", "Archived", "🔒 Vault", "🚫 Blocked"]

    // Deduplicated & Privacy-Isolated Clean Conversations (LOCK-140 + LOCK-143 + `uid:\(peerUserId)` 1-Row-Per-Peer)
    private var cleanConversations: [DriverConversation] {
        var seen = Set<String>()
        var seenPeers = Set<String>()
        var result: [DriverConversation] = []
        let sorted = conversations.filter { $0.isAllowedForDriverViewer }.sorted { a, b in
            if a.isPinned != b.isPinned { return a.isPinned && !b.isPinned }
            return false
        }
        for c in sorted {
            let key = c.conversationId > 0 ? "id_\(c.conversationId)" : "u_\(c.uuid)"
            if seen.contains(key) { continue }
            seen.insert(key)

            if !c.isGroup && !c.isBroadcast && c.bookingId == 0 {
                let normName = c.title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                var peerKeys: [String] = []
                if c.peerUserId > 0 {
                    peerKeys.append("uid:\(c.peerUserId)")
                }
                if normName.contains("sheraz aslam") || normName.contains("lipslay support") {
                    peerKeys.append("support:sheraz_aslam")
                } else if normName.contains("lipslay official agency") {
                    peerKeys.append("support:lipslay_agency")
                }
                let rawDigits = c.peerPhone.filter { $0.isNumber }
                if rawDigits.count >= 9 { peerKeys.append("ph:\(rawDigits.suffix(9))") }
                if !normName.isEmpty && peerKeys.isEmpty { peerKeys.append("name:\(normName)") }
                if peerKeys.contains(where: { seenPeers.contains($0) }) { continue }
                for pk in peerKeys { seenPeers.insert(pk) }
            }
            result.append(c)
        }
        return result
    }

    private var activeUnreadMessagesCount: Int {
        cleanConversations
            .filter { !archivedIds.contains($0.uuid) && !blockedIds.contains($0.uuid) }
            .reduce(0) { $0 + $1.unread }
    }

    private var activeUnreadChatsCount: Int {
        cleanConversations
            .filter { !archivedIds.contains($0.uuid) && !blockedIds.contains($0.uuid) && $0.unread > 0 }
            .count
    }

    /// Strict 24-Hour Status Filter (`created_at` <= 24h & `expires_at` > now)
    private var active24hStories: [[String: Any]] {
        let now = Date()
        return stories.filter { st in
            let role = st.string("user_role", fallback: st.dict("user")?.string("role") ?? "").lowercased()
            if ["customer", "client", "user", "buyer", "member"].contains(role) { return false }

            let expiresStr = st.string("expires_at")
            if let expDate = DriverChatMessageItem.parseServerDate(expiresStr) {
                return expDate > now
            }
            let createdStr = st.string("created_at")
            if let createdDate = DriverChatMessageItem.parseServerDate(createdStr) {
                return now.timeIntervalSince(createdDate) <= 86_400
            }
            return true
        }
    }

    private func storyUniqueKey(_ st: [String: Any]) -> String {
        let sid = st.string("id", fallback: st.string("uuid"))
        if !sid.isEmpty { return sid }
        let uid = st.int("user_id", fallback: st.dict("user")?.int("id") ?? 0)
        return "u_\(uid)_\(st.string("created_at"))"
    }

    private func markStoryViewed(_ st: [String: Any]) {
        let key = storyUniqueKey(st)
        guard !key.isEmpty else { return }
        viewedStoryIds.insert(key)
        UserDefaults.standard.set(Array(viewedStoryIds), forKey: "driver_viewed_story_ids")
    }

    private func filterCount(_ filter: String) -> Int {
        switch filter {
        case "All": return cleanConversations.filter { !archivedIds.contains($0.uuid) && !blockedIds.contains($0.uuid) && !lockedIds.contains($0.uuid) }.count
        case "Unread": return cleanConversations.filter { !archivedIds.contains($0.uuid) && !blockedIds.contains($0.uuid) && !lockedIds.contains($0.uuid) && $0.unread > 0 }.count
        case "Dispatch": return cleanConversations.filter { !archivedIds.contains($0.uuid) && !blockedIds.contains($0.uuid) && !lockedIds.contains($0.uuid) && $0.bookingId > 0 }.count
        case "Direct": return cleanConversations.filter { !archivedIds.contains($0.uuid) && !blockedIds.contains($0.uuid) && !lockedIds.contains($0.uuid) && $0.isDirect }.count
        case "Groups": return cleanConversations.filter { !archivedIds.contains($0.uuid) && !blockedIds.contains($0.uuid) && !lockedIds.contains($0.uuid) && $0.isGroup }.count
        case "Pinned": return cleanConversations.filter { !archivedIds.contains($0.uuid) && !blockedIds.contains($0.uuid) && !lockedIds.contains($0.uuid) && $0.isPinned }.count
        case "Archived": return cleanConversations.filter { archivedIds.contains($0.uuid) && !lockedIds.contains($0.uuid) }.count
        case "🔒 Vault": return cleanConversations.filter { lockedIds.contains($0.uuid) }.count
        case "🚫 Blocked": return cleanConversations.filter { blockedIds.contains($0.uuid) && !lockedIds.contains($0.uuid) }.count
        default: return 0
        }
    }

    private var filtered: [DriverConversation] {
        cleanConversations.filter { c in
            let matchesSearch = searchText.isEmpty ||
                c.title.localizedCaseInsensitiveContains(searchText) ||
                c.subtitle.localizedCaseInsensitiveContains(searchText)
            if !matchesSearch { return false }
            let isArch = archivedIds.contains(c.uuid)
            let isBlk = blockedIds.contains(c.uuid)
            let isLocked = lockedIds.contains(c.uuid)
            if selectedFilter == "🔒 Vault" {
                return isVaultUnlocked && isLocked
            }
            if isLocked { return false }
            switch selectedFilter {
            case "Archived": return isArch
            case "🚫 Blocked": return isBlk
            case "Unread": return !isArch && !isBlk && c.unread > 0
            case "Dispatch": return !isArch && !isBlk && c.bookingId > 0
            case "Direct": return !isArch && !isBlk && c.isDirect
            case "Groups": return !isArch && !isBlk && c.isGroup
            case "Pinned": return !isArch && !isBlk && c.isPinned
            default: return !isArch && !isBlk
            }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let modBanner = moderationBanner {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.shield.fill")
                            .foregroundStyle(.white)
                        Text(modBanner)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                        Spacer()
                        Button {
                            moderationBanner = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.white.opacity(0.85))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(DriverTheme.emerald)
                }

                // Header + 3-Dot (`⋮`) Overflow Menu
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Chats")
                            .font(.title2.weight(.heavy))
                            .foregroundStyle(DriverTheme.ink)
                        let unreadMsgs = activeUnreadMessagesCount
                        let unreadChats = activeUnreadChatsCount
                        Text(
                            unreadMsgs > 0
                                ? "\(unreadMsgs) unread in \(unreadChats) dispatch \(unreadChats == 1 ? "chat" : "chats")"
                                : "Coordinate with Salon Experts, Fleet & Dispatch"
                        )
                        .font(.caption)
                        .foregroundStyle(unreadMsgs > 0 ? DriverTheme.teal : DriverTheme.textMuted)
                    }
                    Spacer()

                    Button {
                        showCallHistorySheet = true
                    } label: {
                        Image(systemName: "phone.badge.clock")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(DriverTheme.ink)
                            .frame(width: 36, height: 36)
                            .background(DriverTheme.surfaceElevated)
                            .clipShape(Circle())
                    }

                    Button {
                        showNewChatSheet = true
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(DriverTheme.teal)
                            .clipShape(Circle())
                    }

                    // 3-Dot (`⋮`) Overflow Menu
                    Menu {
                        Button {
                            Task {
                                _ = try? await DriverAPIClient.shared.post("v1/chat/conversations/mark-all-read")
                                await MainActor.run {
                                    DriverSessionStore.shared.setUnreadChatsCount(0)
                                }
                                await loadInbox(silent: false)
                            }
                        } label: {
                            let unreadSum = activeUnreadMessagesCount
                            Label(unreadSum > 0 ? "Mark all as read (\(unreadSum))" : "Mark all as read", systemImage: "checkmark.circle.fill")
                        }
                        Button {
                            showStarredMessagesSheet = true
                        } label: {
                            Label("Starred Messages", systemImage: "star.fill")
                        }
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
                            showNewChatSheet = true
                        } label: {
                            Label("Contacts", systemImage: "person.crop.circle.badge.plus")
                        }
                        Button {
                            showContactsPrivacySheet = true
                        } label: {
                            Label("Contacts & Privacy", systemImage: "person.crop.circle.badge.checkmark")
                        }
                        Button {
                            isSelectionMode.toggle()
                            selectedConvUuids.removeAll()
                        } label: {
                            Label(isSelectionMode ? "Exit Multi-Select" : "Select Chats", systemImage: "checkmark.circle")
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
                            selectedFilter = (selectedFilter == "Archived") ? "All" : "Archived"
                        } label: {
                            Label("Archived Chats", systemImage: "archivebox.fill")
                        }
                        Button {
                            if isVaultUnlocked {
                                selectedFilter = (selectedFilter == "🔒 Vault") ? "All" : "🔒 Vault"
                            } else {
                                showVaultPinSheet = true
                            }
                        } label: {
                            Label("Locked Chat Vault", systemImage: "lock.fill")
                        }
                        Divider()
                        Button {
                            showContactsPrivacySheet = true
                        } label: {
                            Label("Chat & Privacy Settings", systemImage: "lock.shield.fill")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .rotationEffect(.degrees(90))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(DriverTheme.ink)
                            .frame(width: 36, height: 36)
                            .background(DriverTheme.surfaceElevated)
                            .clipShape(Circle())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 8)

                // Stories / Status Row (24h Filtered + `#94A3B8` Viewed Rings)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        Button {
                            showStorySheet = true
                        } label: {
                            VStack(spacing: 4) {
                                ZStack(alignment: .bottomTrailing) {
                                    DriverAvatarView(url: auth.user?.avatar, name: auth.user?.name ?? "Me", size: 48)
                                        .overlay(Circle().stroke(DriverTheme.teal, lineWidth: 2))
                                    Image(systemName: "plus.circle.fill")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(DriverTheme.teal)
                                        .background(Circle().fill(DriverTheme.background))
                                }
                                Text("My Status")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(DriverTheme.ink)
                            }
                        }
                        .buttonStyle(.plain)

                        ForEach(driverStableRows(active24hStories) { st in
                            storyUniqueKey(st)
                        }) { row in
                            let st = row.element
                            let viewed = viewedStoryIds.contains(storyUniqueKey(st))
                            let ringColor = viewed
                                ? Color(red: 0.580, green: 0.639, blue: 0.722) // #94A3B8
                                : DriverTheme.emerald
                            Button {
                                markStoryViewed(st)
                                activeStoryItem = st
                            } label: {
                                VStack(spacing: 4) {
                                    DriverAvatarView(
                                        url: st.string("user_avatar", fallback: st.string("avatar")),
                                        name: st.string("user_name", fallback: "Fleet"),
                                        size: 48
                                    )
                                    .overlay(Circle().stroke(ringColor, lineWidth: 2.2))
                                    Text(st.string("user_name", fallback: "Team").components(separatedBy: " ").first ?? "Team")
                                        .font(.system(size: 10))
                                        .foregroundStyle(DriverTheme.textMuted)
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }

                // Compact 40pt Pill Search Bar
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(DriverTheme.textMuted)
                    TextField("Search experts, fleet, dispatch, order #...", text: $searchText)
                        .font(.subheadline)
                        .foregroundStyle(DriverTheme.ink)
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(DriverTheme.textMuted)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 40)
                .background(DriverTheme.surface)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(DriverTheme.border, lineWidth: 1))
                .padding(.horizontal, 16)

                // Filter Pills with Deduplicated Counts
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(filters, id: \.self) { f in
                            let selected = selectedFilter == f
                            let count = filterCount(f)
                            Button {
                                if f == "🔒 Vault" && !isVaultUnlocked {
                                    showVaultPinSheet = true
                                } else {
                                    selectedFilter = f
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
                                            .background(selected ? Color.white.opacity(0.22) : DriverTheme.surfaceElevated)
                                            .clipShape(Capsule())
                                    }
                                }
                                .foregroundStyle(selected ? .white : DriverTheme.textMuted)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(selected ? DriverTheme.teal : DriverTheme.surface)
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(selected ? DriverTheme.teal : DriverTheme.border, lineWidth: 1))
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }

                if selectedFilter == "🔒 Vault" && isVaultUnlocked {
                    HStack(spacing: 8) {
                        Image(systemName: "lock.open.fill")
                            .font(.caption)
                            .foregroundStyle(DriverPalette.amber)
                        Text("Chat Vault Unlocked")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(DriverTheme.ink)
                        Spacer()
                        Button("Lock Vault") {
                            isVaultUnlocked = false
                            selectedFilter = "All"
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(DriverPalette.amber)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(DriverTheme.surfaceElevated)
                }

                if isLoading && cleanConversations.isEmpty {
                    Spacer()
                    ProgressView().tint(DriverTheme.teal)
                    Spacer()
                } else if filtered.isEmpty {
                    Spacer()
                    VStack(spacing: 14) {
                        Image(systemName: "bubble.left.and.bubble.right.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(DriverTheme.textMuted.opacity(0.5))
                        Text("No dispatch chats in \(selectedFilter)")
                            .font(.headline)
                            .foregroundStyle(DriverTheme.ink)
                        Text("Tap below to message your assigned Salon Expert or Dispatch team.")
                            .font(.caption)
                            .foregroundStyle(DriverTheme.textMuted)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 40)
                        Button {
                            showNewChatSheet = true
                        } label: {
                            Label("Start Team Chat", systemImage: "plus.bubble.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 11)
                                .background(DriverTheme.teal)
                                .clipShape(Capsule())
                        }
                    }
                    Spacer()
                } else {
                    List {
                        ForEach(filtered) { conv in
                            Button {
                                if isSelectionMode {
                                    if selectedConvUuids.contains(conv.uuid) {
                                        selectedConvUuids.remove(conv.uuid)
                                    } else {
                                        selectedConvUuids.insert(conv.uuid)
                                    }
                                } else {
                                    activeConversation = conv
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    if isSelectionMode {
                                        let isSel = selectedConvUuids.contains(conv.uuid)
                                        Image(systemName: isSel ? "checkmark.circle.fill" : "circle")
                                            .font(.title3)
                                            .foregroundStyle(isSel ? DriverTheme.teal : DriverTheme.textMuted)
                                    }
                                    whatsappFlatDriverRow(conv)
                                }
                            }
                            .buttonStyle(.plain)
                            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                            .listRowBackground(DriverTheme.background)
                            .listRowSeparatorTint(DriverTheme.border.opacity(0.45))
                            .alignmentGuide(.listRowSeparatorLeading) { _ in 62 }
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button {
                                    togglePin(conv)
                                } label: {
                                    Label(conv.isPinned ? "Unpin" : "Pin", systemImage: conv.isPinned ? "pin.slash.fill" : "pin.fill")
                                }
                                .tint(DriverPalette.amber)
                                Button {
                                    toggleArchive(conv)
                                } label: {
                                    Label(archivedIds.contains(conv.uuid) ? "Unarchive" : "Archive", systemImage: "archivebox.fill")
                                }
                                .tint(DriverTheme.teal)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    pendingClearOrDeleteConv = conv
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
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
                                    toggleArchive(conv)
                                } label: {
                                    Label(archivedIds.contains(conv.uuid) ? "📤 Unarchive Chat" : "📥 Archive Chat", systemImage: "archivebox")
                                }
                                Button {
                                    toggleVaultLock(conv)
                                } label: {
                                    Label(
                                        lockedIds.contains(conv.uuid) ? "Remove from Vault" : "Lock in Vault",
                                        systemImage: lockedIds.contains(conv.uuid) ? "lock.open.fill" : "lock.fill"
                                    )
                                }
                                Button {
                                    toggleMute(conv)
                                } label: {
                                    Label(conv.isMuted ? "Unmute Notifications" : "Mute Notifications", systemImage: "bell.slash")
                                }
                                Divider()
                                Button {
                                    toggleBlock(conv)
                                } label: {
                                    Label(
                                        blockedIds.contains(conv.uuid) ? "Unblock Peer" : "Block Peer",
                                        systemImage: blockedIds.contains(conv.uuid) ? "hand.raised.slash" : "hand.raised.fill"
                                    )
                                }
                                Button(role: .destructive) {
                                    reportingConv = conv
                                } label: {
                                    Label("Report Chat…", systemImage: "exclamationmark.bubble.fill")
                                }
                                Divider()
                                Button(role: .destructive) {
                                    pendingClearOrDeleteConv = conv
                                } label: {
                                    Label("Clear or Delete Chat…", systemImage: "trash")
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

                if isSelectionMode {
                    HStack(spacing: 10) {
                        Button {
                            if selectedConvUuids.count == filtered.count {
                                selectedConvUuids.removeAll()
                            } else {
                                selectedConvUuids = Set(filtered.map(\.uuid))
                            }
                        } label: {
                            Text(selectedConvUuids.count == filtered.count && !filtered.isEmpty ? "Clear All" : "Select All")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(DriverTheme.ink)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(DriverTheme.surfaceElevated)
                                .clipShape(Capsule())
                        }

                        Spacer()

                        Button {
                            bulkArchiveSelected()
                        } label: {
                            Label("Archive (\(selectedConvUuids.count))", systemImage: "archivebox.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(selectedConvUuids.isEmpty ? DriverTheme.ink : .white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(selectedConvUuids.isEmpty ? DriverTheme.surfaceElevated : DriverTheme.teal)
                                .clipShape(Capsule())
                        }
                        .disabled(selectedConvUuids.isEmpty)

                        Button(role: .destructive) {
                            bulkDeleteSelected()
                        } label: {
                            Label("Delete (\(selectedConvUuids.count))", systemImage: "trash.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(selectedConvUuids.isEmpty ? DriverTheme.ink : .white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(selectedConvUuids.isEmpty ? DriverTheme.surfaceElevated : DriverPalette.danger)
                                .clipShape(Capsule())
                        }
                        .disabled(selectedConvUuids.isEmpty)

                        Button("Cancel") {
                            isSelectionMode = false
                            selectedConvUuids.removeAll()
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(DriverTheme.textMuted)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(DriverTheme.surface)
                }
            }
            .background(DriverTheme.background.ignoresSafeArea())
            .navigationBarHidden(true)
            .toolbarBackground(DriverTheme.background, for: .navigationBar)
            .confirmationDialog(
                "Report Chat",
                isPresented: Binding(
                    get: { reportingConv != nil },
                    set: { if !$0 { reportingConv = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let target = reportingConv {
                    Button("Spam or Scam", role: .destructive) {
                        reportConversation(target, reason: "Spam or Scam")
                        reportingConv = nil
                    }
                    Button("Harassment or Abusive Behavior", role: .destructive) {
                        reportConversation(target, reason: "Harassment or Abusive Behavior")
                        reportingConv = nil
                    }
                    Button("Inappropriate Content", role: .destructive) {
                        reportConversation(target, reason: "Inappropriate Content")
                        reportingConv = nil
                    }
                    Button("Safety Concern", role: .destructive) {
                        reportConversation(target, reason: "Safety Concern")
                        reportingConv = nil
                    }
                }
                Button("Cancel", role: .cancel) {
                    reportingConv = nil
                }
            } message: {
                Text("Lipslay Trust & Safety reviews all reports within 24 hours.")
            }
            .confirmationDialog(
                "Clear or Delete Chat?",
                isPresented: Binding(
                    get: { pendingClearOrDeleteConv != nil },
                    set: { if !$0 { pendingClearOrDeleteConv = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let target = pendingClearOrDeleteConv {
                    Button("Clear Messages Only", role: .destructive) {
                        clearChat(target)
                        pendingClearOrDeleteConv = nil
                    }
                    Button("Delete Entire Chat", role: .destructive) {
                        deleteChat(target)
                        pendingClearOrDeleteConv = nil
                    }
                }
                Button("Cancel", role: .cancel) {
                    pendingClearOrDeleteConv = nil
                }
            } message: {
                Text("Choose whether to clear message history or remove this conversation from your inbox.")
            }
            .navigationDestination(item: $activeConversation) { conv in
                DriverChatThreadView(
                    conversationId: conv.conversationId,
                    conversationUuid: conv.uuid,
                    peerTitle: conv.title,
                    peerAvatar: conv.avatar,
                    peerPhone: conv.peerPhone,
                    peerUserId: conv.peerUserId,
                    orderId: conv.bookingId,
                    isBroadcast: conv.isBroadcast,
                    initialPeerOnline: conv.isOnline,
                    peerRoleLabel: conv.peerRole
                )
            }
            .sheet(isPresented: $showNewChatSheet) {
                DriverNewChatContactSheet { selectedConv in
                    showNewChatSheet = false
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 300_000_000)
                        activeConversation = selectedConv
                    }
                }
            }
            .sheet(isPresented: $showNewGroupSheet) {
                DriverNewGroupSheet(isBroadcast: false) { createdConv in
                    showNewGroupSheet = false
                    Task { await loadInbox(silent: true) }
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 300_000_000)
                        activeConversation = createdConv
                    }
                }
            }
            .sheet(isPresented: $showNewBroadcastSheet) {
                DriverNewGroupSheet(isBroadcast: true) { createdConv in
                    showNewBroadcastSheet = false
                    Task { await loadInbox(silent: true) }
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 300_000_000)
                        activeConversation = createdConv
                    }
                }
            }
            .sheet(isPresented: $showCallHistorySheet) {
                DriverCallHistorySheet()
            }
            .sheet(isPresented: $showStarredMessagesSheet) {
                DriverStarredMessagesSheet(
                    onOpenConversation: { convUuid, convTitle in
                        showStarredMessagesSheet = false
                        let matched = cleanConversations.first { $0.uuid == convUuid }
                            ?? conversations.first { $0.uuid == convUuid }
                        let target = matched ?? DriverConversation(
                            id: "uuid_\(convUuid)",
                            conversationId: Int(convUuid) ?? 0,
                            uuid: convUuid,
                            title: convTitle,
                            subtitle: "",
                            avatar: "",
                            time: "",
                            unread: 0,
                            isGroup: false,
                            isBroadcast: false,
                            isOnline: false,
                            peerPhone: "",
                            peerRole: "staff",
                            bookingId: 0,
                            isPinned: false,
                            isMuted: false
                        )
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 250_000_000)
                            activeConversation = target
                        }
                    }
                )
            }
            .sheet(isPresented: $showContactsDisclosureSheet) {
                DriverContactsDisclosureSheet(
                    onAllow: {
                        disclosureHandledAction = true
                        showContactsDisclosureSheet = false
                        Task {
                            let granted = await DriverContactAutoObserver.shared.requestAccessAndRefresh()
                            if granted {
                                await loadInbox(silent: false)
                            } else if DriverContactAutoObserver.shared.isPermissionDeniedOrRestricted {
                                showContactsDeniedSettingsAlert = true
                            }
                        }
                    },
                    onSkip: {
                        disclosureHandledAction = true
                        DriverContactSyncService.snoozeDisclosure72h()
                        showContactsDisclosureSheet = false
                    },
                    onOpenPrivacySettings: {
                        disclosureHandledAction = true
                        showContactsDisclosureSheet = false
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 250_000_000)
                            showContactsPrivacySheet = true
                        }
                    }
                )
            }
            .onChange(of: showContactsDisclosureSheet) { _, isPresented in
                if isPresented {
                    disclosureHandledAction = false
                } else if !disclosureHandledAction {
                    DriverContactSyncService.snoozeDisclosure72h()
                }
            }
            .alert("Contacts Access Disabled", isPresented: $showContactsDeniedSettingsAlert) {
                Button("Open iOS Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                Button("Not Now", role: .cancel) {}
            } message: {
                Text("Contacts permission is turned off in iOS Settings. Open iOS Settings to enable Contacts access for dispatch and fleet team matching.")
            }
            .sheet(isPresented: $showContactsPrivacySheet) {
                DriverContactsPrivacySettingsSheet()
            }
            .sheet(isPresented: $showVaultPinSheet) {
                DriverChatVaultPinSheet {
                    isVaultUnlocked = true
                    selectedFilter = "🔒 Vault"
                }
            }
            .sheet(isPresented: $showStorySheet) {
                DriverStoryComposerSheet {
                    Task { await loadInbox(silent: true) }
                }
            }
            .sheet(isPresented: Binding(
                get: { activeStoryItem != nil },
                set: { if !$0 { activeStoryItem = nil } }
            )) {
                if let st = activeStoryItem {
                    let stUid = st.int("user_id", fallback: st.dict("user")?.int("id") ?? 0)
                    let stName = st.string("user_name", fallback: st.dict("user")?.string("name", fallback: "Fleet Member") ?? "Fleet Member")
                    let stAvatar = st.string("user_avatar", fallback: st.string("avatar"))
                    DriverStatusViewerSheet(
                        story: st,
                        onMessagePeer: {
                            activeStoryItem = nil
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 300_000_000)
                                if stUid > 0 {
                                    let conv = await DriverChatResolution.resolveUserConversation(
                                        userId: stUid,
                                        fallbackTitle: stName
                                    )
                                    activeConversation = conv
                                } else if let existing = cleanConversations.first {
                                    activeConversation = existing
                                }
                            }
                        },
                        onViewProfile: {
                            activeStoryItem = nil
                            storyProfileUserId = stUid
                            storyProfileName = stName
                            storyProfileAvatar = stAvatar
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 300_000_000)
                                showStoryProfileSheet = true
                            }
                        }
                    )
                }
            }
            .sheet(isPresented: $showStoryProfileSheet) {
                DriverContactProfileSheet(
                    userId: storyProfileUserId,
                    fallbackName: storyProfileName,
                    fallbackAvatar: storyProfileAvatar
                )
            }
            .fullScreenCover(item: $lightboxItem) { item in
                DriverMediaLightboxSheet(item: item)
            }
            .onAppear {
                blockedIds = Set(UserDefaults.standard.stringArray(forKey: "driver_blocked_conv_ids") ?? [])
                viewedStoryIds = Set(UserDefaults.standard.stringArray(forKey: "driver_viewed_story_ids") ?? [])
                DriverQueueRealtime.shared.connectIfNeeded()
            }
            .onReceive(NotificationCenter.default.publisher(for: .driverRealtimeChatEvent)) { _ in
                guard DriverApiClient.isAppInForeground else { return }
                Task { await loadInbox(silent: true) }
            }
            .task {
                DriverScheduledOutboxStore.shared.startAutoDispatcherIfNeeded()
                if !didScheduleAutoContactsDisclosure && session.isLoggedIn {
                    didScheduleAutoContactsDisclosure = true
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                        guard !Task.isCancelled else { return }
                        guard session.isLoggedIn else { return }
                        guard !showContactsDisclosureSheet && !showNewChatSheet && !showContactsPrivacySheet else { return }
                        if DriverContactAutoObserver.shared.canAutoPresentSoftDisclosure {
                            showContactsDisclosureSheet = true
                        }
                    }
                }
                await loadInbox(silent: false)
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 4_500_000_000)
                    if Task.isCancelled { break }
                    if DriverApiClient.isAppInForeground {
                        await loadInbox(silent: true)
                    }
                }
            }
        }
    }

    private func whatsappFlatDriverRow(_ conv: DriverConversation) -> some View {
        let draftText = UserDefaults.standard.string(forKey: "draft_\(conv.uuid)") ?? ""
        let isLastOutgoing = conv.lastMessageSenderId > 0 && conv.lastMessageSenderId == DriverSessionStore.shared.userId

        return HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                Button {
                    if !conv.avatar.isEmpty {
                        lightboxItem = DriverLightboxItem(url: conv.avatar, title: conv.title)
                    } else {
                        activeConversation = conv
                    }
                } label: {
                    DriverAvatarView(url: conv.avatar, name: conv.title, size: 50)
                }
                .buttonStyle(.plain)

                if conv.isOnline {
                    Circle()
                        .fill(Color(red: 0.063, green: 0.725, blue: 0.506)) // #10B981
                        .frame(width: 11, height: 11)
                        .overlay(Circle().stroke(DriverTheme.background, lineWidth: 2))
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(conv.title)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(DriverTheme.ink)
                        .lineLimit(1)

                    if conv.bookingId > 0 {
                        Text("Job #\(conv.bookingId)")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(DriverPalette.amber)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(DriverPalette.amber.opacity(0.15))
                            .clipShape(Capsule())
                    } else if conv.isBroadcast {
                        Text("Broadcast")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(DriverPalette.amber)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(DriverPalette.amber.opacity(0.15))
                            .clipShape(Capsule())
                    } else if conv.isGroup {
                        Text("Group")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(DriverTheme.teal)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(DriverTheme.teal.opacity(0.15))
                            .clipShape(Capsule())
                    } else {
                        Text("Expert")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(DriverTheme.emerald)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(DriverTheme.emerald.opacity(0.15))
                            .clipShape(Capsule())
                    }

                    Spacer(minLength: 4)

                    if conv.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(DriverPalette.amber)
                    }

                    Text(conv.time)
                        .font(.system(size: 11, weight: conv.unread > 0 ? .bold : .regular))
                        .foregroundStyle(conv.unread > 0 ? DriverTheme.emerald : DriverTheme.textMuted)
                }

                HStack(spacing: 5) {
                    let isMissedSnippet = conv.subtitle.lowercased().contains("missed voice call") || conv.subtitle.lowercased().contains("missed video call") || conv.subtitle.lowercased().contains("missed call")
                    if !draftText.isEmpty {
                        Text("Draft: \(draftText)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color(red: 0.882, green: 0.114, blue: 0.282)) // #E11D48
                            .lineLimit(1)
                    } else {
                        if !isMissedSnippet && isLastOutgoing {
                            let tickGlyph = conv.lastDeliveryStatus == "sent" ? "✓" : "✓✓"
                            let tickColor: Color = conv.lastDeliveryStatus == "read"
                                ? Color(red: 0.055, green: 0.647, blue: 0.914) // Sky-blue #0EA5E9
                                : DriverTheme.textMuted
                            Text(tickGlyph)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(tickColor)
                        }

                        Text(conv.subtitle)
                            .font(.system(size: 13))
                            .foregroundStyle(isMissedSnippet ? DriverPalette.danger : (conv.unread > 0 ? DriverTheme.ink : DriverTheme.textMuted))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if conv.unread > 0 {
                        Text("\(conv.unread)")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(DriverTheme.emerald)
                            .clipShape(Capsule())
                    }
                }
            }
        }
        .frame(height: 68)
        .contentShape(Rectangle())
    }

    private func togglePin(_ conv: DriverConversation) {
        let newState = !conv.isPinned
        UserDefaults.standard.set(newState, forKey: "driver_chat_pin_\(conv.id)")
        if let idx = conversations.firstIndex(where: { $0.id == conv.id }) {
            conversations[idx].isPinned = newState
        }
    }

    private func toggleArchive(_ conv: DriverConversation) {
        let willArchive = !archivedIds.contains(conv.uuid)
        if willArchive {
            archivedIds.insert(conv.uuid)
        } else {
            archivedIds.remove(conv.uuid)
        }
        UserDefaults.standard.set(Array(archivedIds), forKey: "archived_conv_ids")
        if !conv.uuid.isEmpty {
            Task {
                _ = try? await DriverAPIClient.shared.post(
                    "messenger/conversations/\(conv.uuid)/clear-archive",
                    body: ["action": willArchive ? "archive" : "unarchive"]
                )
            }
        }
    }

    private func toggleVaultLock(_ conv: DriverConversation) {
        if !DriverKeychain.hasVaultPin() && !lockedIds.contains(conv.uuid) {
            showVaultPinSheet = true
            return
        }
        if lockedIds.contains(conv.uuid) {
            lockedIds.remove(conv.uuid)
            moderationBanner = "\(conv.title) removed from Vault."
        } else {
            lockedIds.insert(conv.uuid)
            moderationBanner = "\(conv.title) moved to 🔒 Vault."
        }
        UserDefaults.standard.set(Array(lockedIds), forKey: "driver_locked_chat_ids")
    }

    private func bulkArchiveSelected() {
        for uuid in selectedConvUuids {
            archivedIds.insert(uuid)
        }
        UserDefaults.standard.set(Array(archivedIds), forKey: "archived_conv_ids")
        let count = selectedConvUuids.count
        selectedConvUuids.removeAll()
        isSelectionMode = false
        moderationBanner = "Archived \(count) \(count == 1 ? "chat" : "chats")."
    }

    private func bulkDeleteSelected() {
        let targets = cleanConversations.filter { selectedConvUuids.contains($0.uuid) }
        for conv in targets {
            deleteChat(conv)
        }
        let count = targets.count
        selectedConvUuids.removeAll()
        isSelectionMode = false
        moderationBanner = "Deleted \(count) \(count == 1 ? "chat" : "chats")."
    }

    private func clearChat(_ conv: DriverConversation) {
        Task {
            if conv.conversationId > 0 {
                _ = try? await DriverAPIClient.shared.post("v1/chat/conversations/\(conv.conversationId)/clear")
                _ = try? await DriverAPIClient.shared.delete("v1/chat/conversations/\(conv.conversationId)/messages")
            }
            if !conv.uuid.isEmpty {
                _ = try? await DriverAPIClient.shared.post(
                    "messenger/conversations/\(conv.uuid)/clear-archive",
                    body: ["action": "clear"]
                )
            }
            await loadInbox(silent: true)
        }
    }

    private func deleteChat(_ conv: DriverConversation) {
        conversations.removeAll { $0.id == conv.id }
        Task {
            var deleted = false
            if conv.conversationId > 0 {
                deleted = (try? await DriverAPIClient.shared.delete("v1/chat/conversations/\(conv.conversationId)")) != nil
            }
            if !deleted && !conv.uuid.isEmpty {
                _ = try? await DriverAPIClient.shared.delete("messenger/conversations/\(conv.uuid)")
            }
        }
    }

    private func toggleMute(_ conv: DriverConversation) {
        let newState = !conv.isMuted
        UserDefaults.standard.set(newState, forKey: "driver_chat_mute_\(conv.id)")
        if let idx = conversations.firstIndex(where: { $0.id == conv.id }) {
            conversations[idx].isMuted = newState
        }
    }

    private func toggleBlock(_ conv: DriverConversation) {
        let wasBlocked = blockedIds.contains(conv.uuid)
        if wasBlocked {
            blockedIds.remove(conv.uuid)
        } else {
            blockedIds.insert(conv.uuid)
        }
        UserDefaults.standard.set(Array(blockedIds), forKey: "driver_blocked_conv_ids")
        if conv.peerUserId > 0 {
            var blockedUsers = Set(UserDefaults.standard.array(forKey: "driver_blocked_user_ids") as? [Int] ?? [])
            if wasBlocked {
                blockedUsers.remove(conv.peerUserId)
            } else {
                blockedUsers.insert(conv.peerUserId)
            }
            UserDefaults.standard.set(Array(blockedUsers), forKey: "driver_blocked_user_ids")
            Task {
                _ = try? await DriverAPIClient.shared.post("v1/chat/users/\(conv.peerUserId)/block", body: ["blocked": !wasBlocked])
            }
        }
        moderationBanner = wasBlocked ? "\(conv.title) unblocked." : "\(conv.title) blocked and moved to 🚫 Blocked."
    }

    private func reportConversation(_ conv: DriverConversation, reason: String) {
        moderationBanner = "Report submitted (\(reason)). Our safety team will review shortly."
        Task {
            _ = try? await DriverAPIClient.shared.post("user/report", body: [
                "target_type": "conversation",
                "target_id": conv.conversationId > 0 ? conv.conversationId : conv.peerUserId,
                "conversation_id": conv.conversationId,
                "conversation_uuid": conv.uuid,
                "reported_user_id": conv.peerUserId,
                "reason": reason
            ])
        }
    }

    private func loadInbox(silent: Bool) async {
        if !silent && conversations.isEmpty { isLoading = true }
        defer { if !silent { isLoading = false } }

        blockedIds = Set(UserDefaults.standard.stringArray(forKey: "driver_blocked_conv_ids") ?? [])

        var merged: [DriverConversation] = []
        var seenKeys = Set<String>()

        if let res = try? await DriverAPIClient.shared.get("v1/chat/conversations") {
            let list = res.dictArray("data").isEmpty
                ? (res.dictArray("conversations").isEmpty ? res.dict("data")?.dictArray("conversations") ?? [] : res.dictArray("conversations"))
                : res.dictArray("data")
            for raw in list {
                let item = DriverConversation.parse(raw)
                guard item.isAllowedForDriverViewer else { continue }
                let key = item.conversationId > 0 ? "id_\(item.conversationId)" : "u_\(item.uuid)"
                if !seenKeys.contains(key) {
                    seenKeys.insert(key)
                    merged.append(item)
                }
            }
        }

        if let res = try? await DriverAPIClient.shared.get("messenger/inbox") {
            let list = res.dictArray("conversations").isEmpty
                ? (res.dict("data")?.dictArray("conversations") ?? res.dictArray("data"))
                : res.dictArray("conversations")
            for raw in list {
                let item = DriverConversation.parse(raw)
                guard item.isAllowedForDriverViewer else { continue }
                let key = item.conversationId > 0 ? "id_\(item.conversationId)" : "u_\(item.uuid)"
                if !seenKeys.contains(key) {
                    seenKeys.insert(key)
                    merged.append(item)
                }
            }
        }

        // Send `/delivered` receipt ack for unread conversations once so sender sees grey double-ticks `✓✓`
        for conv in merged where conv.unread > 0 && !conv.uuid.isEmpty {
            if !ackedDeliveredUuids.contains(conv.uuid) {
                ackedDeliveredUuids.insert(conv.uuid)
                let targetUuid = conv.uuid
                Task {
                    _ = try? await DriverAPIClient.shared.post("messenger/conversations/\(targetUuid)/delivered")
                }
            }
        }

        if !merged.isEmpty || conversations.isEmpty {
            conversations = merged
        }

        let unreadTotal = cleanConversations
            .filter { !archivedIds.contains($0.uuid) && !blockedIds.contains($0.uuid) }
            .reduce(0) { $0 + $1.unread }
        await MainActor.run {
            DriverSessionStore.shared.setUnreadChatsCount(unreadTotal)
        }

        if !silent {
            if let stRes = try? await DriverAPIClient.shared.get("messenger/status-feed") {
                let list = stRes.dictArray("statuses").isEmpty
                    ? (stRes.dictArray("stories").isEmpty ? stRes.dictArray("data") : stRes.dictArray("stories"))
                    : stRes.dictArray("statuses")
                if !list.isEmpty { stories = list }
            }
            if stories.isEmpty, let stRes = try? await DriverAPIClient.shared.get("messenger/stories") {
                stories = stRes.dictArray("stories").isEmpty ? stRes.dictArray("data") : stRes.dictArray("stories")
            }
        }
    }
}

// MARK: - Driver Chat Thread View (LOCK-143..LOCK-171 Full Parity)

private enum DriverThreadDisplayItem: Identifiable {
    case dateHeader(id: String, label: String)
    case coalescedMissedCalls(id: String, count: Int, isVideo: Bool, lastTime: String)
    case message(DriverChatMessageItem)

    var id: String {
        switch self {
        case .dateHeader(let id, _):
            return id
        case .coalescedMissedCalls(let id, _, _, _):
            return id
        case .message(let m):
            return "msg_\(m.id)_\(m.actionKey)"
        }
    }
}

struct DriverChatThreadView: View {
    private var auth: DriverAuthStore { .shared }
    @ObservedObject private var session = DriverSessionStore.shared
    @StateObject private var voiceRecorder = DriverVoiceNoteRecorder()
    @Environment(\.dismiss) private var dismiss

    let conversationId: Int
    let conversationUuid: String
    let peerTitle: String
    var peerAvatar: String = ""
    var peerPhone: String = ""
    var peerUserId: Int = 0
    var orderId: Int = 0
    var shipmentId: Int = 0
    var targetRole: String = "staff"
    var showsCloseButton: Bool = false
    var isBroadcast: Bool = false
    var initialPeerOnline: Bool = false
    var peerRoleLabel: String = ""

    @State private var resolvedConvId: Int = 0
    @State private var resolvedUuid: String = ""
    @State private var resolvedPeerUserId: Int = 0
    @State private var lockedPeerTitle: String = ""
    @State private var isPeerOnlineLive: Bool = false
    @State private var isPeerTyping: Bool = false
    @State private var typingClearTask: Task<Void, Never>?
    @State private var subscribedChannelKey: String = ""

    @State private var messages: [DriverChatMessageItem] = []
    @State private var deletedForMeKeys: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "driver_deleted_for_me_msg_ids") ?? [])
    @State private var draft = ""
    @State private var isLoading = true
    @State private var isSending = false
    @State private var replyToMessage: DriverChatMessageItem?
    @State private var editingMessage: DriverChatMessageItem?
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showDocumentImporter = false
    @State private var callStatusBanner: String?
    @State private var threadErrorBanner: String?
    @State private var showSafetyBanner = false
    @State private var showContactProfileSheet = false
    @State private var pinnedMessagePreview = ""
    @State private var forwardingMessageText: String? = nil
    @State private var lightboxItem: DriverLightboxItem? = nil
    @State private var showScrollToBottomButton = false
    @State private var unreadBelowCount = 0
    @State private var showCameraStudio = false
    @State private var isViewOnceMode = false
    @State private var openedViewOnceIds: Set<Int> = []
    @State private var viewOnceTextAlertBody: String? = nil
    @State private var showClearOrDeleteDialog = false
    @State private var showReportDialog = false
    @State private var isPeerBlocked = false
    @State private var showScheduleMessageSheet = false
    @State private var showAttachmentSheet = false
    @State private var showPhotoPicker = false
    @State private var showCreatePollSheet = false
    @State private var showScheduledOutboxSheet = false
    @State private var showStarredMessagesSheet = false
    @State private var starredNavigationTarget: DriverConversation? = nil
    @ObservedObject private var scheduledOutbox = DriverScheduledOutboxStore.shared

    // 1-Touch Mic Gesture State
    @State private var didInitiateMicHold = false
    @State private var didCancelMicHold = false

    private let reactionEmojis = ["👍", "🚗", "📍", "✅", "🙏", "❤️"]

    private var threadStorageIdentifier: String {
        if !resolvedUuid.isEmpty { return resolvedUuid }
        if !conversationUuid.isEmpty { return conversationUuid }
        if resolvedConvId > 0 { return "\(resolvedConvId)" }
        if conversationId > 0 { return "\(conversationId)" }
        if orderId > 0 { return "order_\(orderId)" }
        if shipmentId > 0 { return "shipment_\(shipmentId)" }
        if peerUserId > 0 { return "user_\(peerUserId)" }
        return peerTitle.lowercased().replacingOccurrences(of: " ", with: "_")
    }

    private var draftStorageKey: String {
        "draft_\(threadStorageIdentifier)"
    }

    private var pinStorageKey: String {
        "pinned_msg_driver_\(threadStorageIdentifier)"
    }

    private var safetyBannerKey: String {
        "safety_banner_dismissed_driver_\(threadStorageIdentifier)"
    }

    private var headerRoleSubtitle: String {
        if isPeerTyping { return "typing…" }
        if isBroadcast { return "Broadcast Campaign" }
        if isPeerOnlineLive { return "Online" }
        if orderId > 0 { return "Order #\(orderId) • Salon Specialist" }
        if shipmentId > 0 { return "Shipment #\(shipmentId) • Dispatch" }
        let cleanRole = peerRoleLabel.isEmpty ? targetRole : peerRoleLabel
        if cleanRole.lowercased() == "dispatch" || cleanRole.lowercased() == "admin" {
            return "Fleet Dispatch"
        }
        return "Salon Specialist"
    }

    /// Groups messages with `Today`/`Yesterday`/`dd MMM yyyy` date headers AND coalesces consecutive missed calls!
    private var displayItems: [DriverThreadDisplayItem] {
        let visible = messages.filter { !deletedForMeKeys.contains($0.actionKey) && !deletedForMeKeys.contains("\($0.id)") }
        var output: [DriverThreadDisplayItem] = []
        var lastDateLabel = ""
        var idx = 0

        while idx < visible.count {
            let current = visible[idx]
            let header = current.dateHeaderLabel.isEmpty ? "Today" : current.dateHeaderLabel
            if header != lastDateLabel {
                lastDateLabel = header
                output.append(.dateHeader(id: "hdr_\(header)_\(current.id)", label: header))
            }

            if current.isMissedCallBubble {
                var runCount = 1
                var anyVideo = current.body.lowercased().contains("video")
                var latestTime = current.time
                var scan = idx + 1
                while scan < visible.count {
                    let nextMsg = visible[scan]
                    let nextHeader = nextMsg.dateHeaderLabel.isEmpty ? "Today" : nextMsg.dateHeaderLabel
                    guard nextHeader == header && nextMsg.isMissedCallBubble else { break }
                    runCount += 1
                    if nextMsg.body.lowercased().contains("video") { anyVideo = true }
                    latestTime = nextMsg.time
                    scan += 1
                }
                output.append(.coalescedMissedCalls(
                    id: "missed_\(current.id)_\(runCount)",
                    count: runCount,
                    isVideo: anyVideo,
                    lastTime: latestTime
                ))
                idx = scan
            } else {
                output.append(.message(current))
                idx += 1
            }
        }
        return output
    }

    var body: some View {
        VStack(spacing: 0) {
            if let errBanner = threadErrorBanner ?? voiceRecorder.permissionError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.white)
                    Text(errBanner).font(.caption.weight(.bold)).foregroundStyle(.white)
                    Spacer()
                    Button("Dismiss") {
                        threadErrorBanner = nil
                        voiceRecorder.permissionError = nil
                    }
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white.opacity(0.85))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(DriverPalette.danger)
            }

            if let banner = callStatusBanner {
                HStack {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.white)
                    Text(banner).font(.caption.weight(.bold)).foregroundStyle(.white)
                    Spacer()
                    Button("Dismiss") { callStatusBanner = nil }
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white.opacity(0.8))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(DriverTheme.emerald)
            }

            // Top Pinned Message Banner
            if !pinnedMessagePreview.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "pin.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(DriverPalette.amber)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Pinned Message")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(DriverPalette.amber)
                        Text(pinnedMessagePreview)
                            .font(.caption)
                            .foregroundStyle(DriverTheme.ink)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        pinnedMessagePreview = ""
                        UserDefaults.standard.removeObject(forKey: pinStorageKey)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(DriverTheme.textMuted)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(DriverTheme.surfaceElevated)
            }

            // One-time persisted "First-time safety check" banner
            if showSafetyBanner && messages.count <= 1 && !messages.contains(where: { $0.isMe }) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                        .font(.subheadline)
                        .foregroundStyle(DriverTheme.teal)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("First-time safety check")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(DriverTheme.ink)
                        Text("Coordinate pickups and drop-offs directly with your assigned Salon Expert or Dispatch.")
                            .font(.caption2)
                            .foregroundStyle(DriverTheme.textMuted)
                    }
                    Spacer()
                    Button {
                        UserDefaults.standard.set(true, forKey: safetyBannerKey)
                        withAnimation { showSafetyBanner = false }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(DriverTheme.textMuted)
                    }
                }
                .padding(12)
                .background(DriverTheme.surfaceElevated)
                .overlay(Rectangle().frame(height: 1).foregroundStyle(DriverTheme.border), alignment: .bottom)
            }

            if isLoading && displayItems.isEmpty {
                Spacer()
                ProgressView().tint(DriverTheme.teal)
                Spacer()
            } else if displayItems.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    DriverAvatarView(url: peerAvatar, name: lockedPeerTitle.isEmpty ? peerTitle : lockedPeerTitle, size: 64)
                    Text("Chat with \(lockedPeerTitle.isEmpty ? peerTitle : lockedPeerTitle)")
                        .font(.headline)
                        .foregroundStyle(DriverTheme.ink)
                    Text(isBroadcast ? "Send a broadcast update to all recipients in this campaign." : "Send a message, voice note, live location, or photo below to coordinate pickup & drop-off.")
                        .font(.caption)
                        .foregroundStyle(DriverTheme.textMuted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 40)
                }
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ZStack(alignment: .bottomTrailing) {
                        ScrollView {
                            LazyVStack(spacing: 10) {
                                ForEach(Array(displayItems.enumerated()), id: \.element.id) { idx, item in
                                    switch item {
                                    case .dateHeader(_, let label):
                                        Text(label)
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(DriverTheme.textMuted)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 4)
                                            .background(DriverTheme.surfaceElevated.opacity(0.9))
                                            .clipShape(Capsule())
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 4)

                                    case .coalescedMissedCalls(_, let count, let isVid, let lastTime):
                                        coalescedMissedCallCard(count: count, isVideo: isVid, timeLabel: lastTime)

                                    case .message(let m):
                                        messageBubble(m)
                                    }
                                }
                                Color.clear
                                    .frame(height: 1)
                                    .id("THREAD_BOTTOM_ANCHOR")
                                    .onAppear {
                                        showScrollToBottomButton = false
                                        unreadBelowCount = 0
                                    }
                            }
                            .padding(16)
                        }
                        .onChange(of: messages.count) { oldCount, newCount in
                            if showScrollToBottomButton && newCount > oldCount {
                                unreadBelowCount += (newCount - oldCount)
                            } else {
                                withAnimation { proxy.scrollTo("THREAD_BOTTOM_ANCHOR", anchor: .bottom) }
                            }
                        }

                        if showScrollToBottomButton {
                            Button {
                                withAnimation {
                                    proxy.scrollTo("THREAD_BOTTOM_ANCHOR", anchor: .bottom)
                                    showScrollToBottomButton = false
                                    unreadBelowCount = 0
                                }
                            } label: {
                                ZStack(alignment: .topTrailing) {
                                    Circle()
                                        .fill(DriverTheme.surfaceElevated)
                                        .frame(width: 40, height: 40)
                                        .overlay(Image(systemName: "chevron.down").foregroundStyle(DriverTheme.ink))
                                    if unreadBelowCount > 0 {
                                        Text("\(unreadBelowCount)")
                                            .font(.system(size: 10, weight: .heavy))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 2)
                                            .background(DriverTheme.teal)
                                            .clipShape(Capsule())
                                            .offset(x: 4, y: -4)
                                    }
                                }
                            }
                            .padding(14)
                        }
                    }
                }
            }

            // Inline 15-Minute Edit Banner
            if let editing = editingMessage {
                HStack(spacing: 8) {
                    Rectangle().fill(DriverPalette.amber).frame(width: 3, height: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Editing message")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(DriverPalette.amber)
                        Text(editing.body)
                            .font(.caption)
                            .foregroundStyle(DriverTheme.ink)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        editingMessage = nil
                        draft = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(DriverTheme.textMuted)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(DriverTheme.surfaceElevated)
            } else if let reply = replyToMessage {
                HStack(spacing: 8) {
                    Rectangle().fill(DriverTheme.teal).frame(width: 3, height: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Replying to message")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(DriverTheme.teal)
                        Text(reply.body)
                            .font(.caption)
                            .foregroundStyle(DriverTheme.ink)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button { replyToMessage = nil } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(DriverTheme.textMuted)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(DriverTheme.surfaceElevated)
            }

            if isViewOnceMode && !voiceRecorder.isRecording {
                HStack(spacing: 6) {
                    Image(systemName: "1.circle.fill")
                        .foregroundStyle(DriverTheme.emerald)
                    Text("View-Once enabled: next photo/video or message disappears after viewing")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(DriverTheme.emerald)
                    Spacer()
                    Button("Off") { isViewOnceMode = false }
                        .font(.caption2.bold())
                        .foregroundStyle(DriverTheme.textMuted)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 5)
                .background(DriverTheme.surfaceElevated)
            }

            let pendingScheduledCount = scheduledOutbox.items(forConversationId: resolvedConvId > 0 ? resolvedConvId : conversationId, uuid: !resolvedUuid.isEmpty ? resolvedUuid : conversationUuid).count
            if pendingScheduledCount > 0 {
                Button {
                    showScheduledOutboxSheet = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "clock.badge.checkmark.fill")
                            .foregroundStyle(DriverPalette.amber)
                        Text("\(pendingScheduledCount) scheduled message\(pendingScheduledCount == 1 ? "" : "s") queued")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(DriverTheme.ink)
                        Spacer()
                        Text("View Queue")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(DriverTheme.teal)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(DriverTheme.textMuted)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(DriverTheme.surfaceElevated)
                }
                .buttonStyle(.plain)
            }

            // Locked Hands-Free Voice Recording Bar
            if voiceRecorder.isRecording && voiceRecorder.isLocked {
                lockedVoiceRecordingBar
            } else {
                composerBar
            }
        }
        .background(DriverTheme.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(DriverTheme.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            if showsCloseButton {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "xmark")
                                .font(.subheadline.weight(.bold))
                            Text("Close")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(DriverTheme.ink)
                    }
                }
            }
            ToolbarItem(placement: .principal) {
                Button {
                    showContactProfileSheet = true
                } label: {
                    HStack(spacing: 8) {
                        ZStack(alignment: .bottomTrailing) {
                            DriverAvatarView(
                                url: peerAvatar,
                                name: lockedPeerTitle.isEmpty ? peerTitle : lockedPeerTitle,
                                size: 32
                            )
                            if isPeerOnlineLive && !isBroadcast {
                                Circle()
                                    .fill(DriverTheme.emerald)
                                    .frame(width: 9, height: 9)
                                    .overlay(Circle().stroke(DriverTheme.background, lineWidth: 1.5))
                            }
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(lockedPeerTitle.isEmpty ? peerTitle : lockedPeerTitle)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(DriverTheme.ink)
                                .lineLimit(1)
                            Text(headerRoleSubtitle)
                                .font(.system(size: 10.5, weight: (isPeerOnlineLive || isPeerTyping) ? .semibold : .regular))
                                .foregroundStyle((isPeerOnlineLive || isPeerTyping) ? DriverTheme.emerald : DriverTheme.textMuted)
                                .lineLimit(1)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !isBroadcast {
                    Button {
                        Task { await startCall(isVideo: false) }
                    } label: {
                        Image(systemName: "phone.fill").foregroundStyle(DriverTheme.ink)
                    }
                    Button {
                        Task { await startCall(isVideo: true) }
                    } label: {
                        Image(systemName: "video.fill").foregroundStyle(DriverTheme.teal)
                    }
                }
                Menu {
                    Button {
                        showContactProfileSheet = true
                    } label: {
                        Label("View Contact Profile", systemImage: "person.crop.circle")
                    }
                    Button {
                        Task { await sendLiveLocationPin() }
                    } label: {
                        Label("Share Live Location", systemImage: "location.fill")
                    }
                    Button {
                        showScheduleMessageSheet = true
                    } label: {
                        Label("Schedule Message", systemImage: "clock.badge.checkmark")
                    }
                    Button {
                        showCreatePollSheet = true
                    } label: {
                        Label("Create Poll", systemImage: "chart.bar.doc.horizontal")
                    }
                    Button {
                        showScheduledOutboxSheet = true
                    } label: {
                        Label("Scheduled Outbox", systemImage: "tray.full")
                    }
                    Button {
                        showStarredMessagesSheet = true
                    } label: {
                        Label("Starred Messages", systemImage: "star.fill")
                    }
                    Divider()
                    Button {
                        toggleThreadBlock()
                    } label: {
                        Label(
                            isPeerBlocked ? "Unblock Peer" : "Block Peer",
                            systemImage: isPeerBlocked ? "hand.raised.slash" : "hand.raised.fill"
                        )
                    }
                    Button(role: .destructive) {
                        showReportDialog = true
                    } label: {
                        Label("Report Chat…", systemImage: "exclamationmark.bubble.fill")
                    }
                    Divider()
                    Button(role: .destructive) {
                        showClearOrDeleteDialog = true
                    } label: {
                        Label("Clear or Delete Chat…", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").foregroundStyle(DriverTheme.ink)
                }
            }
        }
        .confirmationDialog(
            "Report Chat",
            isPresented: $showReportDialog,
            titleVisibility: .visible
        ) {
            Button("Spam or Scam", role: .destructive) {
                submitThreadReport(reason: "Spam or Scam")
            }
            Button("Harassment or Abusive Behavior", role: .destructive) {
                submitThreadReport(reason: "Harassment or Abusive Behavior")
            }
            Button("Inappropriate Content", role: .destructive) {
                submitThreadReport(reason: "Inappropriate Content")
            }
            Button("Safety Concern", role: .destructive) {
                submitThreadReport(reason: "Safety Concern")
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Lipslay Trust & Safety reviews all reports within 24 hours.")
        }
        .confirmationDialog(
            "Clear or Delete Chat?",
            isPresented: $showClearOrDeleteDialog,
            titleVisibility: .visible
        ) {
            Button("Clear Messages Only", role: .destructive) {
                messages.removeAll()
                Task {
                    if resolvedConvId > 0 {
                        _ = try? await DriverAPIClient.shared.post("v1/chat/conversations/\(resolvedConvId)/clear")
                        _ = try? await DriverAPIClient.shared.delete("v1/chat/conversations/\(resolvedConvId)/messages")
                    }
                    if !resolvedUuid.isEmpty {
                        _ = try? await DriverAPIClient.shared.post(
                            "messenger/conversations/\(resolvedUuid)/clear-archive",
                            body: ["action": "clear"]
                        )
                    }
                }
            }
            Button("Delete Entire Chat", role: .destructive) {
                Task {
                    var deleted = false
                    if resolvedConvId > 0 {
                        deleted = (try? await DriverAPIClient.shared.delete("v1/chat/conversations/\(resolvedConvId)")) != nil
                    }
                    if !deleted && !resolvedUuid.isEmpty {
                        _ = try? await DriverAPIClient.shared.delete("messenger/conversations/\(resolvedUuid)")
                    }
                    await MainActor.run { dismiss() }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .fullScreenCover(isPresented: $showCameraStudio) {
            DriverCameraStudioSheet(title: "Chat Camera (0.5x–3x)", mode: .photoAndVideo) { captured in
                Task { await sendCapturedCameraMedia(captured) }
            }
        }
        .alert("View-Once Message", isPresented: Binding(
            get: { viewOnceTextAlertBody != nil },
            set: { if !$0 { viewOnceTextAlertBody = nil } }
        )) {
            Button("Close", role: .cancel) { viewOnceTextAlertBody = nil }
        } message: {
            Text(viewOnceTextAlertBody ?? "")
        }
        .fileImporter(
            isPresented: $showDocumentImporter,
            allowedContentTypes: [.pdf, .plainText, .commaSeparatedText, .zip, .data, .item],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let fileUrl = urls.first {
                Task { await sendDocumentAttachment(fileUrl: fileUrl) }
            }
        }
        .sheet(isPresented: $showContactProfileSheet) {
            DriverContactProfileSheet(
                userId: resolvedPeerUserId > 0 ? resolvedPeerUserId : (peerUserId > 0 ? peerUserId : resolvedConvId),
                fallbackName: lockedPeerTitle.isEmpty ? peerTitle : lockedPeerTitle,
                fallbackAvatar: peerAvatar
            )
        }
        .sheet(isPresented: Binding(
            get: { forwardingMessageText != nil },
            set: { if !$0 { forwardingMessageText = nil } }
        )) {
            DriverForwardMessagePickerSheet(messageText: forwardingMessageText ?? "") {
                forwardingMessageText = nil
            }
        }
        .fullScreenCover(item: $lightboxItem) { item in
            DriverMediaLightboxSheet(item: item)
        }
        .sheet(isPresented: $showScheduleMessageSheet) {
            DriverScheduleMessageSheet(initialMessage: draft) { text, scheduledDate in
                Task {
                    await scheduleMessage(text: text, scheduledAt: scheduledDate)
                }
            }
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotoItem, matching: .any(of: [.images, .videos]))
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                let isVideoAsset = newItem.supportedContentTypes.contains { ut in
                    ut.conforms(to: .movie) || ut.conforms(to: .video) || ut.conforms(to: .mpeg4Movie) || ut.conforms(to: .quickTimeMovie)
                }
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    if isVideoAsset || Self.looksLikeVideoData(data) {
                        await sendVideoAttachment(data: data)
                    } else {
                        await sendImageAttachment(data: data)
                    }
                }
                selectedPhotoItem = nil
            }
        }
        .sheet(isPresented: $showAttachmentSheet) {
            DriverThreadAttachmentSheet(
                isViewOnceMode: $isViewOnceMode,
                scheduledCount: scheduledOutbox.items(forConversationId: resolvedConvId > 0 ? resolvedConvId : conversationId, uuid: !resolvedUuid.isEmpty ? resolvedUuid : conversationUuid).count,
                onCamera: { showCameraStudio = true },
                onPhotos: { showPhotoPicker = true },
                onDocument: { showDocumentImporter = true },
                onLocation: { Task { await sendLiveLocationPin() } },
                onPoll: { showCreatePollSheet = true },
                onSchedule: { showScheduleMessageSheet = true },
                onScheduledQueue: { showScheduledOutboxSheet = true }
            )
        }
        .sheet(isPresented: $showCreatePollSheet) {
            DriverCreatePollSheet { question, options, allowMultiple in
                Task {
                    await sendPoll(question: question, options: options, allowMultiple: allowMultiple)
                }
            }
        }
        .sheet(isPresented: $showScheduledOutboxSheet) {
            DriverScheduledOutboxSheet(
                conversationId: resolvedConvId > 0 ? resolvedConvId : conversationId,
                conversationUuid: !resolvedUuid.isEmpty ? resolvedUuid : conversationUuid
            )
        }
        .sheet(isPresented: $showStarredMessagesSheet) {
            DriverStarredMessagesSheet(
                onOpenConversation: { convUuid, convTitle in
                    showStarredMessagesSheet = false
                    let currentUuid = !resolvedUuid.isEmpty ? resolvedUuid : conversationUuid
                    if convUuid == currentUuid {
                        return
                    }
                    let target = DriverConversation(
                        id: "uuid_\(convUuid)",
                        conversationId: Int(convUuid) ?? 0,
                        uuid: convUuid,
                        title: convTitle,
                        subtitle: "",
                        avatar: "",
                        time: "",
                        unread: 0,
                        isGroup: false,
                        isBroadcast: false,
                        isOnline: false,
                        peerPhone: "",
                        peerRole: "staff",
                        bookingId: 0,
                        isPinned: false,
                        isMuted: false
                    )
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        starredNavigationTarget = target
                    }
                },
                onUnstarred: { messageUuid in
                    if let idx = messages.firstIndex(where: { $0.actionKey == messageUuid }) {
                        messages[idx].isStarred = false
                    }
                }
            )
        }
        .navigationDestination(item: $starredNavigationTarget) { conv in
            DriverChatThreadView(
                conversationId: conv.conversationId,
                conversationUuid: conv.uuid,
                peerTitle: conv.title,
                peerAvatar: conv.avatar,
                peerPhone: conv.peerPhone,
                peerUserId: conv.peerUserId,
                orderId: conv.bookingId,
                isBroadcast: conv.isBroadcast,
                initialPeerOnline: conv.isOnline,
                peerRoleLabel: conv.peerRole
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: .driverRealtimeChatEvent)) { note in
            let info = (note.userInfo as? [String: Any]) ?? [:]
            let eventName = info.string("event")
            let payload = info.dict("payload") ?? info
            if eventName.localizedCaseInsensitiveContains("Typing") {
                let typerId = payload.int("user_id", fallback: payload.int("sender_id"))
                if typerId > 0 && typerId != session.userId {
                    isPeerTyping = true
                    typingClearTask?.cancel()
                    typingClearTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 3_500_000_000)
                        isPeerTyping = false
                    }
                }
            } else if eventName.localizedCaseInsensitiveContains("Presence") {
                let uid = payload.int("user_id", fallback: payload.int("id"))
                let targetPeer = resolvedPeerUserId > 0 ? resolvedPeerUserId : peerUserId
                if targetPeer > 0 && uid == targetPeer {
                    isPeerOnlineLive = payload.string("status").lowercased() == "online" || payload.bool("is_online")
                }
            } else if DriverApiClient.isAppInForeground {
                Task { await loadMessages(showSpinner: false) }
            }
        }
        .onDisappear {
            typingClearTask?.cancel()
            if voiceRecorder.isRecording {
                voiceRecorder.cancelRecording()
            }
            if !subscribedChannelKey.isEmpty {
                DriverQueueRealtime.shared.unsubscribeFromConversation(subscribedChannelKey)
                subscribedChannelKey = ""
            }
        }
        .task {
            DriverScheduledOutboxStore.shared.startAutoDispatcherIfNeeded()
            resolvedConvId = conversationId
            resolvedUuid = conversationUuid
            resolvedPeerUserId = peerUserId
            isPeerOnlineLive = initialPeerOnline
            if lockedPeerTitle.isEmpty {
                lockedPeerTitle = peerTitle
            }
            deletedForMeKeys = Set(UserDefaults.standard.stringArray(forKey: "driver_deleted_for_me_msg_ids") ?? [])
            let blockedConvIds = Set(UserDefaults.standard.stringArray(forKey: "driver_blocked_conv_ids") ?? [])
            let blockedUsers = Set(UserDefaults.standard.array(forKey: "driver_blocked_user_ids") as? [Int] ?? [])
            isPeerBlocked = (!threadStorageIdentifier.isEmpty && blockedConvIds.contains(threadStorageIdentifier)) || (peerUserId > 0 && blockedUsers.contains(peerUserId))
            if draft.isEmpty, let savedDraft = UserDefaults.standard.string(forKey: draftStorageKey), !savedDraft.isEmpty {
                draft = savedDraft
            }
            if let savedPin = UserDefaults.standard.string(forKey: pinStorageKey), !savedPin.isEmpty {
                pinnedMessagePreview = savedPin
            }
            showSafetyBanner = !UserDefaults.standard.bool(forKey: safetyBannerKey)
            _ = await ensureConversationResolved()
            let subKey = !resolvedUuid.isEmpty ? resolvedUuid : (resolvedConvId > 0 ? "\(resolvedConvId)" : "")
            if !subKey.isEmpty {
                subscribedChannelKey = subKey
                DriverQueueRealtime.shared.subscribeToConversation(subKey)
            }
            await refreshLivePeerPresence()
            await loadMessages(showSpinner: true)
            await markAsRead()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if Task.isCancelled { break }
                if DriverApiClient.isAppInForeground {
                    await loadMessages(showSpinner: false)
                }
            }
        }
    }

    // MARK: - Composer & Real 1-Touch Mic Controls

    @ViewBuilder
    private var composerBar: some View {
        HStack(spacing: 6) {
            if voiceRecorder.isRecording {
                // Active Press-and-Hold Slide-to-Cancel / Slide-Up-to-Lock Strip
                Circle()
                    .fill(Color.red)
                    .frame(width: 9, height: 9)
                Text(String(format: "%d:%02d", voiceRecorder.durationSeconds / 60, voiceRecorder.durationSeconds % 60))
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(DriverTheme.ink)

                HStack(spacing: 2) {
                    ForEach(0..<voiceRecorder.waveformBars.count, id: \.self) { idx in
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(DriverTheme.teal)
                            .frame(width: 2.5, height: voiceRecorder.waveformBars[idx])
                    }
                }
                .frame(height: 24)

                Spacer()

                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.caption2.bold())
                    Text("Slide to cancel  •  ↑ Lock")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(DriverTheme.textMuted)
                .offset(x: max(-60, voiceRecorder.dragOffsetX * 0.5))
            } else {
                Button {
                    showAttachmentSheet = true
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(DriverTheme.teal)
                        .frame(width: 34, height: 34)
                }

                Button {
                    showCameraStudio = true
                } label: {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(DriverTheme.teal)
                        .clipShape(Circle())
                }

                TextField(editingMessage != nil ? "Edit message..." : "Message...", text: $draft)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(DriverTheme.surfaceElevated)
                    .foregroundStyle(DriverTheme.ink)
                    .clipShape(Capsule())
                    .onChange(of: draft) { _, newValue in
                        guard editingMessage == nil else { return }
                        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                        if trimmed.isEmpty {
                            UserDefaults.standard.removeObject(forKey: draftStorageKey)
                        } else {
                            UserDefaults.standard.set(trimmed, forKey: draftStorageKey)
                        }
                    }
            }

            if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && editingMessage == nil && !isSending {
                // 1-Touch Press-and-Hold Mic Button (Release to Auto-Send, Slide-Left Cancel, Slide-Up Lock)
                ZStack {
                    Circle()
                        .fill(voiceRecorder.isRecording ? DriverPalette.danger : DriverTheme.surfaceElevated)
                        .frame(width: voiceRecorder.isRecording ? 44 : 38, height: voiceRecorder.isRecording ? 44 : 38)
                    Image(systemName: "mic.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(voiceRecorder.isRecording ? .white : DriverTheme.ink)
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !didInitiateMicHold && !voiceRecorder.isRecording {
                                didInitiateMicHold = true
                                didCancelMicHold = false
                                Task {
                                    _ = await voiceRecorder.requestPermissionAndStart()
                                }
                                return
                            }
                            guard voiceRecorder.isRecording, !voiceRecorder.isLocked else { return }
                            voiceRecorder.dragOffsetX = min(0, value.translation.width)
                            voiceRecorder.dragOffsetY = min(0, value.translation.height)

                            if value.translation.width < -75 {
                                didCancelMicHold = true
                                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                                voiceRecorder.cancelRecording()
                            } else if value.translation.height < -65 {
                                voiceRecorder.isLocked = true
                                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                            }
                        }
                        .onEnded { _ in
                            didInitiateMicHold = false
                            if !didCancelMicHold && voiceRecorder.isRecording && !voiceRecorder.isLocked {
                                if let recorded = voiceRecorder.finishRecording() {
                                    Task {
                                        await uploadRecordedVoiceNote(data: recorded.data, duration: recorded.duration)
                                    }
                                }
                            }
                        }
                )
            } else {
                Button {
                    Task { await sendMessage() }
                } label: {
                    if isSending {
                        ProgressView().tint(.white).frame(width: 38, height: 38)
                    } else {
                        Image(systemName: editingMessage != nil ? "checkmark" : "paperplane.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(editingMessage != nil ? DriverTheme.emerald : DriverTheme.teal)
                            .clipShape(Circle())
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .background(DriverTheme.surface)
    }

    @ViewBuilder
    private var lockedVoiceRecordingBar: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(voiceRecorder.isPaused ? Color.orange : Color.red)
                .frame(width: 10, height: 10)
            Text(String(format: "%d:%02d", voiceRecorder.durationSeconds / 60, voiceRecorder.durationSeconds % 60))
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(DriverTheme.ink)

            HStack(spacing: 2) {
                ForEach(0..<voiceRecorder.waveformBars.count, id: \.self) { idx in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(DriverTheme.teal)
                        .frame(width: 2.5, height: voiceRecorder.isPaused ? 6.0 : voiceRecorder.waveformBars[idx])
                }
            }
            .frame(height: 24)

            Spacer()

            Image(systemName: "lock.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(DriverTheme.teal)
                .frame(width: 28, height: 28)
                .background(DriverTheme.surfaceElevated)
                .clipShape(Circle())

            Button {
                voiceRecorder.togglePauseResume()
            } label: {
                Image(systemName: voiceRecorder.isPaused ? "play.fill" : "pause.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(DriverTheme.ink)
                    .frame(width: 30, height: 30)
                    .background(DriverTheme.surfaceElevated)
                    .clipShape(Circle())
            }

            Button(role: .destructive) {
                voiceRecorder.cancelRecording()
            } label: {
                Image(systemName: "trash.fill")
                    .foregroundStyle(DriverPalette.danger)
                    .padding(.horizontal, 4)
            }

            Button {
                if let recorded = voiceRecorder.finishRecording() {
                    Task {
                        await uploadRecordedVoiceNote(data: recorded.data, duration: recorded.duration)
                    }
                }
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(DriverTheme.teal)
            }
        }
        .padding(12)
        .background(DriverTheme.surface)
    }

    // MARK: - Coalesced Missed Call Card & Message Bubble

    @ViewBuilder
    private func coalescedMissedCallCard(count: Int, isVideo: Bool, timeLabel: String) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(DriverPalette.danger.opacity(0.18))
                    .frame(width: 38, height: 38)
                Image(systemName: isVideo ? "video.slash.fill" : "phone.arrow.down.left.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(DriverPalette.danger)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(count > 1 ? "\(count) Missed \(isVideo ? "Video" : "Voice") Calls" : "Missed \(isVideo ? "Video" : "Voice") Call")
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(DriverTheme.ink)
                Text(timeLabel)
                    .font(.system(size: 10.5))
                    .foregroundStyle(DriverTheme.textMuted)
            }
            Spacer()
            Button {
                Task { await startCall(isVideo: isVideo) }
            } label: {
                Text("Call Back")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(DriverTheme.emerald)
                    .clipShape(Capsule())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(DriverTheme.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(DriverPalette.danger.opacity(0.35), lineWidth: 1))
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func messageBubble(_ m: DriverChatMessageItem) -> some View {
        let lowerMedia = m.mediaUrl.lowercased()
        let isVoiceOrAudio = m.type == "audio" || m.type == "voice"
            || lowerMedia.hasSuffix(".m4a") || lowerMedia.hasSuffix(".mp3")
            || lowerMedia.hasSuffix(".wav") || lowerMedia.hasSuffix(".aac")
            || lowerMedia.hasSuffix(".ogg") || lowerMedia.hasSuffix(".caf")
        let isVideoMedia = m.type == "video"
            || lowerMedia.hasSuffix(".mp4") || lowerMedia.hasSuffix(".mov")
            || lowerMedia.hasSuffix(".m4v") || lowerMedia.hasSuffix(".m3u8")
        let isLocationMsg = m.type == "location" || (m.latitude != nil && m.longitude != nil)
        let isDocAttachment = !isVoiceOrAudio && !isVideoMedia && (
            lowerMedia.hasSuffix(".pdf") || lowerMedia.hasSuffix(".doc") || lowerMedia.hasSuffix(".docx")
            || lowerMedia.hasSuffix(".xls") || lowerMedia.hasSuffix(".xlsx") || lowerMedia.hasSuffix(".csv")
            || lowerMedia.hasSuffix(".txt") || lowerMedia.hasSuffix(".zip") || m.type == "file" || m.type == "document"
        )

        HStack {
            if m.isMe { Spacer(minLength: 44) }
            VStack(alignment: m.isMe ? .trailing : .leading, spacing: 4) {
                if !m.replyToSnippet.isEmpty {
                    Text(m.replyToSnippet)
                        .font(.caption2)
                        .foregroundStyle(m.isMe ? .white.opacity(0.9) : DriverTheme.ink.opacity(0.85))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(m.isMe ? Color.black.opacity(0.22) : DriverTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                if m.isViewOnce {
                    let alreadyOpened = m.isViewOnceOpened || openedViewOnceIds.contains(m.id)
                    Button {
                        guard !alreadyOpened else { return }
                        openedViewOnceIds.insert(m.id)
                        Task {
                            if (try? await DriverAPIClient.shared.post("messenger/messages/\(m.actionKey)/consume-view-once")) == nil {
                                _ = try? await DriverAPIClient.shared.post("v1/chat/messages/\(m.id)/view-once")
                            }
                        }
                        if !m.mediaUrl.isEmpty {
                            lightboxItem = DriverLightboxItem(url: m.mediaUrl, title: "View-Once Media")
                        } else if !m.body.isEmpty {
                            viewOnceTextAlertBody = m.body
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: alreadyOpened ? "1.circle" : "1.circle.fill")
                                .font(.subheadline.bold())
                                .foregroundStyle(alreadyOpened ? DriverTheme.textMuted : DriverTheme.emerald)
                            Text(alreadyOpened ? "Opened" : (m.mediaUrl.isEmpty ? "Tap to view message once" : "Tap to view photo/video once"))
                                .font(.caption.weight(.bold))
                                .foregroundStyle(alreadyOpened ? DriverTheme.textMuted : (m.isMe ? .white : DriverTheme.ink))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(m.isMe ? DriverTheme.teal.opacity(alreadyOpened ? 0.35 : 0.85) : DriverTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                    .disabled(alreadyOpened)
                } else if isVoiceOrAudio {
                    DriverInlineVoiceNoteBubble(message: m)
                } else if isLocationMsg {
                    DriverLocationPinBubble(message: m)
                } else if isVideoMedia, let videoUrl = DriverMediaURL.resolve(m.mediaUrl) {
                    DriverInlineVideoBubble(
                        url: videoUrl,
                        caption: m.body,
                        onExpandLightbox: {
                            lightboxItem = DriverLightboxItem(url: m.mediaUrl, title: m.body.isEmpty ? peerTitle : m.body)
                        }
                    )
                } else if !m.mediaUrl.isEmpty && isDocAttachment, let url = DriverMediaURL.resolve(m.mediaUrl) {
                    let docName = url.lastPathComponent.isEmpty ? "Document.pdf" : url.lastPathComponent
                    let ext = (docName.components(separatedBy: ".").last ?? "FILE").uppercased()
                    Link(destination: url) {
                        HStack(spacing: 10) {
                            Text(ext)
                                .font(.system(size: 11, weight: .heavy))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 10)
                                .background(DriverTheme.teal)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(docName)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(DriverTheme.ink)
                                    .lineLimit(1)
                                Text("Tap to open / download")
                                    .font(.system(size: 10))
                                    .foregroundStyle(DriverTheme.textMuted)
                            }
                            Spacer()
                            Image(systemName: "arrow.down.circle.fill")
                                .foregroundStyle(DriverTheme.teal)
                        }
                        .padding(10)
                        .frame(maxWidth: 250)
                        .background(DriverTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                } else if !m.mediaUrl.isEmpty, let url = DriverMediaURL.resolve(m.mediaUrl) {
                    Button {
                        lightboxItem = DriverLightboxItem(url: m.mediaUrl, title: m.body.isEmpty ? peerTitle : m.body)
                    } label: {
                        AsyncImage(url: url) { phase in
                            if case .success(let img) = phase {
                                img.resizable().scaledToFill()
                            } else {
                                ZStack {
                                    DriverTheme.surfaceElevated
                                    Image(systemName: "photo").foregroundStyle(DriverTheme.teal)
                                }
                            }
                        }
                        .frame(maxWidth: 220, maxHeight: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }

                if !m.isViewOnce && !isVoiceOrAudio && !isLocationMsg {
                    if m.isPollBubble, let poll = m.pollData {
                        driverPollCardBubble(m, poll: poll)
                    } else if m.isStructuredBookingCard {
                        driverSanitizedBookingCardBubble(m)
                    } else if !m.body.isEmpty && !isDocAttachment && !(isVideoMedia && (m.body == "🎬 Video" || m.body.isEmpty)) && !(!m.mediaUrl.isEmpty && m.body == "📷 Photo") {
                        Text(m.body)
                            .font(.subheadline)
                            .foregroundStyle(m.isMe ? .white : DriverTheme.ink)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(m.isMe ? DriverTheme.teal : DriverTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                    }
                }

                HStack(spacing: 4) {
                    if !m.reactions.isEmpty {
                        HStack(spacing: 2) {
                            ForEach(m.reactions, id: \.self) { emoji in
                                Text(emoji).font(.caption2)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(DriverTheme.surfaceElevated)
                        .clipShape(Capsule())
                    }
                    if m.isStarred {
                        Image(systemName: "star.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(DriverPalette.amber)
                    }
                    if m.isEdited {
                        Text("Edited")
                            .font(.system(size: 9.5, weight: .medium))
                            .italic()
                            .foregroundStyle(DriverTheme.textMuted)
                    }
                    Text(m.time)
                        .font(.system(size: 10))
                        .foregroundStyle(DriverTheme.textMuted)
                    if m.isMe {
                        let tickGlyph = m.deliveryStatus == "sent" ? "✓" : "✓✓"
                        let tickColor: Color = m.deliveryStatus == "read"
                            ? Color(red: 0.055, green: 0.647, blue: 0.914) // Sky-blue #0EA5E9
                            : DriverTheme.textMuted
                        Text(tickGlyph)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(tickColor)
                    }
                }
            }
            .contextMenu {
                Button { replyToMessage = m } label: {
                    Label("Reply", systemImage: "arrowshape.turn.up.left")
                }
                if m.canEditWithin15Minutes {
                    Button {
                        replyToMessage = nil
                        editingMessage = m
                        draft = m.body
                    } label: {
                        Label("Edit Message", systemImage: "pencil")
                    }
                }
                Button {
                    Task { await toggleStarMessage(m) }
                } label: {
                    Label(m.isStarred ? "Unstar Message" : "Star Message", systemImage: m.isStarred ? "star.slash" : "star.fill")
                }
                Button { forwardingMessageText = m.body } label: {
                    Label("Forward", systemImage: "arrowshape.turn.up.right")
                }
                Button {
                    pinnedMessagePreview = m.body
                    UserDefaults.standard.set(m.body, forKey: pinStorageKey)
                    Task {
                        if !resolvedUuid.isEmpty {
                            _ = try? await DriverAPIClient.shared.post("messenger/conversations/\(resolvedUuid)/messages/\(m.actionKey)/pin", body: ["pin": true])
                        }
                    }
                } label: {
                    Label("Pin Message", systemImage: "pin")
                }
                ForEach(reactionEmojis, id: \.self) { emoji in
                    Button("React \(emoji)") {
                        Task { await reactToMessage(m, emoji: emoji) }
                    }
                }
                if !m.body.isEmpty {
                    Button { UIPasteboard.general.string = m.body } label: {
                        Label("Copy Text", systemImage: "doc.on.doc")
                    }
                }
                Divider()
                Button(role: .destructive) {
                    Task { await deleteMessageForMe(m) }
                } label: {
                    Label("Delete for Me", systemImage: "eye.slash")
                }
                if m.isMe {
                    Button(role: .destructive) {
                        Task { await deleteMessageForEveryone(m) }
                    } label: {
                        Label("Delete for Everyone", systemImage: "trash")
                    }
                }
            }
            if !m.isMe { Spacer(minLength: 44) }
        }
    }

    /// Interactive Atelier Poll Card (`core-chat` Cross-OS Parity)
    private func driverPollCardBubble(_ m: DriverChatMessageItem, poll: DriverChatPollData) -> some View {
        let totalVotes = max(0, poll.totalVotes)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Label("POLL", systemImage: "chart.bar.doc.horizontal.fill")
                    .font(.system(size: 10.5, weight: .heavy))
                    .foregroundStyle(DriverTheme.gold)
                Spacer()
                Text(poll.allowMultiple ? "Multi-select" : "Single vote")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(DriverTheme.textMuted)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(DriverTheme.surface)
                    .clipShape(Capsule())
            }

            Text(poll.question)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(DriverTheme.ink)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 7) {
                ForEach(Array(poll.options.enumerated()), id: \.offset) { idx, optionText in
                    let count = idx < poll.counts.count ? poll.counts[idx] : 0
                    let ratio: CGFloat = totalVotes > 0 ? CGFloat(count) / CGFloat(totalVotes) : 0
                    let pct = totalVotes > 0 ? Int(round(Double(count) * 100.0 / Double(totalVotes))) : 0
                    let isSelected = poll.myVotes.contains(idx)

                    Button {
                        Task { await voteOnPoll(m, optionIndex: idx, optionText: optionText) }
                    } label: {
                        ZStack(alignment: .leading) {
                            GeometryReader { geo in
                                RoundedRectangle(cornerRadius: 10)
                                    .fill((isSelected ? DriverTheme.teal : DriverTheme.border).opacity(isSelected ? 0.24 : 0.45))
                                    .frame(width: max(0, geo.size.width * ratio))
                            }
                            HStack(spacing: 8) {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(isSelected ? DriverTheme.teal : DriverTheme.textMuted)
                                Text(optionText)
                                    .font(.caption.weight(isSelected ? .bold : .medium))
                                    .foregroundStyle(DriverTheme.ink)
                                    .multilineTextAlignment(.leading)
                                Spacer()
                                if totalVotes > 0 || count > 0 {
                                    Text("\(count) · \(pct)%")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(isSelected ? DriverTheme.teal : DriverTheme.textMuted)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 9)
                        }
                        .frame(minHeight: 36)
                        .background(DriverTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(isSelected ? DriverTheme.teal : DriverTheme.border, lineWidth: isSelected ? 1.4 : 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack {
                Text("\(totalVotes) total vote\(totalVotes == 1 ? "" : "s")")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(DriverTheme.textMuted)
                Spacer()
                Text("Tap to vote")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(DriverTheme.teal)
            }
        }
        .padding(13)
        .frame(width: 268, alignment: .leading)
        .background(DriverTheme.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(DriverTheme.gold.opacity(0.45), lineWidth: 1)
        )
    }

    /// LOCK-143 Parity: StructuredBookingCardMessage for Driver persona strips out any customer phone line
    private func driverSanitizedBookingCardBubble(_ m: DriverChatMessageItem) -> some View {
        let sanitizedLines = m.body
            .replacingOccurrences(of: "*BOOKING CONFIRMED*", with: "")
            .components(separatedBy: .newlines)
            .filter { line in
                let l = line.lowercased()
                return !l.contains("customer phone") && !l.contains("client phone") && !l.contains("+971")
            }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "car.fill")
                    .foregroundStyle(DriverTheme.teal)
                Text("DISPATCH ROUTE CARD")
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(DriverTheme.teal)
                Spacer()
            }
            Divider().background(DriverTheme.border)
            Text(sanitizedLines.isEmpty ? "Dispatch route details assigned." : sanitizedLines)
                .font(.caption)
                .foregroundStyle(DriverTheme.ink)
                .lineSpacing(3)
        }
        .padding(14)
        .frame(maxWidth: 270, alignment: .leading)
        .background(DriverTheme.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(DriverTheme.teal.opacity(0.45), lineWidth: 1))
    }

    private static func looksLikeVideoData(_ data: Data) -> Bool {
        guard data.count >= 12 else { return false }
        let headerBytes = [UInt8](data.prefix(12))
        // ISO Base Media File (`ftyp` at offset 4..7 for MP4/MOV/M4V)
        if headerBytes[4] == 0x66 && headerBytes[5] == 0x74 && headerBytes[6] == 0x79 && headerBytes[7] == 0x70 {
            return true
        }
        return false
    }

    // MARK: - Thread Resolution, Presence, Delta Sync & Actions

    private func refreshLivePeerPresence() async {
        let targetUid = resolvedPeerUserId > 0 ? resolvedPeerUserId : peerUserId
        guard targetUid > 0 else { return }
        if let res = try? await DriverAPIClient.shared.get("v1/social-profile/\(targetUid)") {
            let d = res.dict("data") ?? res
            if d["is_online"] != nil || d["online"] != nil {
                isPeerOnlineLive = d.bool("is_online") || d.bool("online")
            }
        }
    }

    private func ensureConversationResolved() async -> Bool {
        if resolvedConvId > 0 || !resolvedUuid.isEmpty {
            return true
        }
        let targetUid = resolvedPeerUserId > 0 ? resolvedPeerUserId : peerUserId
        if targetUid > 0 {
            var body: [String: Any] = [
                "user_id": targetUid,
                "participant_id": targetUid,
                "recipient_id": targetUid
            ]
            if orderId > 0 { body["order_id"] = orderId }
            if let res = try? await DriverAPIClient.shared.post("messenger/open-user", body: body) {
                let d = res.dict("conversation") ?? res.dict("data") ?? res
                let cid = d.int("id") > 0 ? d.int("id") : d.int("conversation_id")
                let uidStr = d.string("uuid", fallback: d.string("conversation_uuid"))
                if cid > 0 || !uidStr.isEmpty {
                    resolvedConvId = cid
                    resolvedUuid = uidStr.isEmpty ? "\(cid)" : uidStr
                    if let pId = d.dict("peer")?.int("id"), pId > 0 {
                        resolvedPeerUserId = pId
                    }
                    if let pOnline = d.dict("peer")?.bool("is_online") {
                        isPeerOnlineLive = pOnline
                    }
                    return true
                }
            }
        }
        if orderId > 0 {
            if let res = try? await DriverAPIClient.shared.post("messenger/open-job", body: [
                "order_id": orderId,
                "job_id": orderId,
                "booking_id": orderId,
                "target": targetRole
            ]) {
                let d = res.dict("conversation") ?? res.dict("data") ?? res
                let cid = d.int("id") > 0 ? d.int("id") : d.int("conversation_id")
                let uidStr = d.string("uuid", fallback: d.string("conversation_uuid"))
                if cid > 0 || !uidStr.isEmpty {
                    resolvedConvId = cid
                    resolvedUuid = uidStr.isEmpty ? "\(cid)" : uidStr
                    if let pId = d.dict("peer")?.int("id"), pId > 0 {
                        resolvedPeerUserId = pId
                    }
                    return true
                }
            }
        }
        if shipmentId > 0 {
            if let res = try? await DriverAPIClient.shared.post("messenger/open-job", body: [
                "shipment_id": shipmentId,
                "b2b_shipment_id": shipmentId,
                "type": "wholesale_support",
                "target": "dispatch"
            ]) {
                let d = res.dict("conversation") ?? res.dict("data") ?? res
                let cid = d.int("id") > 0 ? d.int("id") : d.int("conversation_id")
                let uidStr = d.string("uuid", fallback: d.string("conversation_uuid"))
                if cid > 0 || !uidStr.isEmpty {
                    resolvedConvId = cid
                    resolvedUuid = uidStr.isEmpty ? "\(cid)" : uidStr
                    if let pId = d.dict("peer")?.int("id"), pId > 0 {
                        resolvedPeerUserId = pId
                    }
                    return true
                }
            }
        }
        return false
    }

    private func toggleThreadBlock() {
        let blockKey = !resolvedUuid.isEmpty ? resolvedUuid : threadStorageIdentifier
        var blockedConvs = Set(UserDefaults.standard.stringArray(forKey: "driver_blocked_conv_ids") ?? [])
        let nextBlocked = !isPeerBlocked
        if nextBlocked {
            if !blockKey.isEmpty { blockedConvs.insert(blockKey) }
        } else {
            blockedConvs.remove(blockKey)
        }
        UserDefaults.standard.set(Array(blockedConvs), forKey: "driver_blocked_conv_ids")

        let targetUid = resolvedPeerUserId > 0 ? resolvedPeerUserId : peerUserId
        if targetUid > 0 {
            var blockedUsers = Set(UserDefaults.standard.array(forKey: "driver_blocked_user_ids") as? [Int] ?? [])
            if nextBlocked {
                blockedUsers.insert(targetUid)
            } else {
                blockedUsers.remove(targetUid)
            }
            UserDefaults.standard.set(Array(blockedUsers), forKey: "driver_blocked_user_ids")
            Task {
                _ = try? await DriverAPIClient.shared.post("v1/chat/users/\(targetUid)/block", body: ["blocked": nextBlocked])
            }
        }
        isPeerBlocked = nextBlocked
        let displayTitle = lockedPeerTitle.isEmpty ? peerTitle : lockedPeerTitle
        callStatusBanner = nextBlocked ? "\(displayTitle) blocked." : "\(displayTitle) unblocked."
    }

    private func submitThreadReport(reason: String) {
        callStatusBanner = "Report submitted (\(reason)). Thank you for keeping Lipslay safe."
        let targetUid = resolvedPeerUserId > 0 ? resolvedPeerUserId : peerUserId
        Task {
            _ = try? await DriverAPIClient.shared.post("user/report", body: [
                "target_type": "conversation",
                "target_id": resolvedConvId > 0 ? resolvedConvId : targetUid,
                "conversation_id": resolvedConvId,
                "conversation_uuid": resolvedUuid,
                "reported_user_id": targetUid,
                "reason": reason
            ])
        }
    }

    private func loadMessages(showSpinner: Bool) async {
        if showSpinner { isLoading = true }
        defer { if showSpinner { isLoading = false } }

        if resolvedConvId == 0 && resolvedUuid.isEmpty {
            let resolved = await ensureConversationResolved()
            guard resolved else { return }
        }

        let currentUserId = auth.user?.id ?? session.userId
        let lastServerId = showSpinner ? 0 : (messages.filter { $0.id > 0 && $0.id < 900_000 }.map(\.id).max() ?? 0)
        var rawMessages: [[String: Any]] = []
        var usedDelta = false

        let idToTry = resolvedConvId > 0 ? "\(resolvedConvId)" : (Int(resolvedUuid) != nil ? resolvedUuid : "")
        if lastServerId > 0 && !resolvedUuid.isEmpty {
            if let res = try? await DriverAPIClient.shared.get(
                "messenger/conversations/\(resolvedUuid)/messages",
                query: ["after_id": "\(lastServerId)", "limit": "60"]
            ) {
                let delta = res.dictArray("messages").isEmpty
                    ? (res.dict("data")?.dictArray("messages") ?? res.dictArray("data"))
                    : res.dictArray("messages")
                if !delta.isEmpty {
                    rawMessages = delta
                    usedDelta = true
                }
            }
        }

        if rawMessages.isEmpty && !usedDelta {
            if !idToTry.isEmpty {
                var query: [String: String] = ["page": "1"]
                if lastServerId > 0 { query["after_id"] = "\(lastServerId)" }
                if let res = try? await DriverAPIClient.shared.get("v1/chat/conversations/\(idToTry)/messages", query: query) {
                    let list = res.dictArray("data").isEmpty
                        ? (res.dictArray("messages").isEmpty ? res.dict("data")?.dictArray("messages") ?? [] : res.dictArray("messages"))
                        : res.dictArray("data")
                    if !list.isEmpty { rawMessages = list }
                }
            }

            if rawMessages.isEmpty && !resolvedUuid.isEmpty {
                if let res = try? await DriverAPIClient.shared.get("messenger/conversations/\(resolvedUuid)/messages", query: ["limit": "60"]) {
                    let list = res.dictArray("messages").isEmpty
                        ? (res.dict("data")?.dictArray("messages") ?? res.dictArray("data"))
                        : res.dictArray("messages")
                    if !list.isEmpty { rawMessages = list }
                }
            }
        }

        guard !rawMessages.isEmpty else { return }

        var parsed = rawMessages.map { DriverChatMessageItem.parse($0, currentUserId: currentUserId) }
        if parsed.count >= 2 && parsed.first!.id > parsed.last!.id {
            parsed.reverse()
        }

        if usedDelta && lastServerId > 0 {
            // Remove optimistic placeholders and append genuinely new delta messages
            var next = messages.filter { $0.id < 900_000 }
            var existingIds = Set(next.map(\.id))
            var hasIncoming = false
            for item in parsed where !existingIds.contains(item.id) {
                existingIds.insert(item.id)
                next.append(item)
                if !item.isMe { hasIncoming = true }
            }
            messages = next
            if hasIncoming {
                await markAsRead()
            }
        } else {
            // Full snapshot sync (updates deliveryStatus `sent -> delivered -> read` & edits cleanly)
            if parsed.count == 1 && messages.count > 1 && lastServerId > 0 && parsed[0].id > lastServerId {
                var next = messages.filter { $0.id < 900_000 }
                if !next.contains(where: { $0.id == parsed[0].id }) {
                    next.append(parsed[0])
                }
                messages = next
            } else {
                messages = parsed
            }
        }
    }

    private func sendMessage() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        // Handle 15-Minute Inline Message Edit
        if let targetEdit = editingMessage {
            editingMessage = nil
            draft = ""
            if let idx = messages.firstIndex(where: { $0.id == targetEdit.id }) {
                messages[idx].body = text
                messages[idx].isEdited = true
            }
            let msgKey = targetEdit.actionKey
            let editBody: [String: Any] = ["body": text, "message": text]
            _ = try? await DriverAPIClient.shared.patch("messenger/messages/\(msgKey)", body: editBody)
            if !resolvedUuid.isEmpty {
                _ = try? await DriverAPIClient.shared.post("messenger/conversations/\(resolvedUuid)/messages/\(msgKey)/edit", body: editBody)
            }
            if targetEdit.id > 0 && targetEdit.id < 900_000 {
                _ = try? await DriverAPIClient.shared.put("v1/chat/messages/\(targetEdit.id)", body: editBody)
            }
            return
        }

        if isPeerBlocked {
            threadErrorBanner = "Unblock this contact from the top-right menu before sending a message."
            return
        }
        isSending = true
        defer { isSending = false }

        guard await ensureConversationResolved() else {
            threadErrorBanner = "Unable to open chat thread right now. Please check your connection and try again."
            return
        }

        threadErrorBanner = nil
        draft = ""
        UserDefaults.standard.removeObject(forKey: draftStorageKey)

        let viewOnceActive = isViewOnceMode
        isViewOnceMode = false

        var payload: [String: Any] = ["message": text, "body": text, "type": "text"]
        if viewOnceActive {
            payload["is_view_once"] = "1"
        }
        let replyPreview = replyToMessage?.body ?? ""
        if let reply = replyToMessage {
            payload["reply_to_id"] = reply.id
            payload["parent_id"] = reply.id
            replyToMessage = nil
        }

        let optimistic = DriverChatMessageItem(
            id: Int.random(in: 900000...999999),
            senderId: auth.user?.id ?? session.userId,
            senderName: auth.user?.name ?? "Driver",
            body: text,
            type: "text",
            mediaUrl: "",
            time: "Just now",
            dateHeaderLabel: "Today",
            createdTimestamp: Date().timeIntervalSince1970,
            isMe: true,
            deliveryStatus: "sent",
            reactions: [],
            replyToSnippet: replyPreview,
            isStarred: false,
            isViewOnce: viewOnceActive
        )
        messages.append(optimistic)

        var sent = false
        if isBroadcast && !resolvedUuid.isEmpty {
            if let _ = try? await DriverAPIClient.shared.post("messenger/broadcasts/\(resolvedUuid)/send", body: payload) {
                sent = true
            }
        }
        let idToTry = resolvedConvId > 0 ? "\(resolvedConvId)" : (Int(resolvedUuid) != nil ? resolvedUuid : "")
        if !sent && !idToTry.isEmpty {
            if let _ = try? await DriverAPIClient.shared.post("v1/chat/conversations/\(idToTry)/messages", body: payload) {
                sent = true
            }
        }
        if !sent && !resolvedUuid.isEmpty {
            if let _ = try? await DriverAPIClient.shared.post("messenger/conversations/\(resolvedUuid)/messages", body: payload) {
                sent = true
            }
        }
        if !sent {
            threadErrorBanner = "Message could not be delivered. Please check your connection."
        }
        await loadMessages(showSpinner: false)
    }

    private func scheduleMessage(text: String, scheduledAt: Date) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard await ensureConversationResolved() else {
            threadErrorBanner = "Unable to schedule message right now."
            return
        }

        // If scheduled within 2 seconds, dispatch immediately to real message endpoint
        if scheduledAt.timeIntervalSinceNow <= 2.0 {
            let iso = ISO8601DateFormatter().string(from: scheduledAt)
            let payload: [String: Any] = [
                "message": trimmed,
                "body": trimmed,
                "type": "text",
                "scheduled_at": iso,
                "is_scheduled": true
            ]
            var sent = false
            if isBroadcast && !resolvedUuid.isEmpty {
                sent = (try? await DriverAPIClient.shared.post("messenger/broadcasts/\(resolvedUuid)/send", body: payload)) != nil
            }
            if !sent && !resolvedUuid.isEmpty {
                sent = (try? await DriverAPIClient.shared.post("messenger/conversations/\(resolvedUuid)/messages", body: payload)) != nil
            }
            let idToTry = resolvedConvId > 0 ? "\(resolvedConvId)" : (Int(resolvedUuid) != nil ? resolvedUuid : "")
            if !sent && !idToTry.isEmpty {
                sent = (try? await DriverAPIClient.shared.post("v1/chat/conversations/\(idToTry)/messages", body: payload)) != nil
            }
            if sent {
                if draft.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed {
                    draft = ""
                    UserDefaults.standard.removeObject(forKey: draftStorageKey)
                }
                callStatusBanner = "Scheduled message dispatched."
                await loadMessages(showSpinner: false)
            } else {
                threadErrorBanner = "Could not send scheduled message. Please check your connection."
            }
            return
        }

        // Persist in local scheduled outbox (auto-dispatches to POST messenger/conversations/{uuid}/messages when due)
        _ = DriverScheduledOutboxStore.shared.enqueue(
            conversationId: resolvedConvId > 0 ? resolvedConvId : conversationId,
            conversationUuid: !resolvedUuid.isEmpty ? resolvedUuid : conversationUuid,
            peerTitle: lockedPeerTitle.isEmpty ? peerTitle : lockedPeerTitle,
            isBroadcast: isBroadcast,
            message: trimmed,
            scheduledAt: scheduledAt
        )
        DriverScheduledOutboxStore.shared.startAutoDispatcherIfNeeded()

        if draft.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed {
            draft = ""
            UserDefaults.standard.removeObject(forKey: draftStorageKey)
        }
        let fmt = DateFormatter()
        fmt.dateStyle = .short
        fmt.timeStyle = .short
        callStatusBanner = "Scheduled for \(fmt.string(from: scheduledAt)) in local outbox."
    }

    private func sendPoll(question: String, options: [String], allowMultiple: Bool) async {
        let cleanQ = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOpts = options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !cleanQ.isEmpty, cleanOpts.count >= 2 else { return }

        if isPeerBlocked {
            threadErrorBanner = "Unblock this contact before creating a poll."
            return
        }
        isSending = true
        defer { isSending = false }

        guard await ensureConversationResolved() else {
            threadErrorBanner = "Unable to open chat thread right now."
            return
        }

        let numbered = cleanOpts.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        let pollText = "📊 Poll: \(cleanQ)\n\(numbered)"
        let pollObj: [String: Any] = [
            "type": "poll",
            "question": cleanQ,
            "options": cleanOpts,
            "allow_multiple": allowMultiple
        ]
        let payload: [String: Any] = [
            "message": pollText,
            "body": pollText,
            "type": "poll",
            "question": cleanQ,
            "options": cleanOpts,
            "allow_multiple": allowMultiple,
            "meta": pollObj,
            "poll": pollObj
        ]

        let optimisticPoll = DriverChatPollData(
            question: cleanQ,
            options: cleanOpts,
            allowMultiple: allowMultiple,
            counts: Array(repeating: 0, count: cleanOpts.count),
            myVotes: []
        )
        let optimistic = DriverChatMessageItem(
            id: Int.random(in: 900000...999999),
            senderId: auth.user?.id ?? session.userId,
            senderName: auth.user?.name ?? "Driver",
            body: pollText,
            type: "poll",
            mediaUrl: "",
            time: "Just now",
            dateHeaderLabel: "Today",
            createdTimestamp: Date().timeIntervalSince1970,
            isMe: true,
            deliveryStatus: "sent",
            reactions: [],
            replyToSnippet: "",
            isStarred: false,
            pollData: optimisticPoll
        )
        messages.append(optimistic)

        var sent = false
        if isBroadcast && !resolvedUuid.isEmpty {
            sent = (try? await DriverAPIClient.shared.post("messenger/broadcasts/\(resolvedUuid)/send", body: payload)) != nil
        }
        if !sent && !resolvedUuid.isEmpty {
            sent = (try? await DriverAPIClient.shared.post("messenger/conversations/\(resolvedUuid)/messages", body: payload)) != nil
        }
        let idToTry = resolvedConvId > 0 ? "\(resolvedConvId)" : (Int(resolvedUuid) != nil ? resolvedUuid : "")
        if !sent && !idToTry.isEmpty {
            sent = (try? await DriverAPIClient.shared.post("v1/chat/conversations/\(idToTry)/messages", body: payload)) != nil
        }
        if !sent {
            threadErrorBanner = "Poll could not be sent. Please check your connection."
        }
        await loadMessages(showSpinner: false)
    }

    private func voteOnPoll(_ m: DriverChatMessageItem, optionIndex: Int, optionText: String) async {
        guard let msgIdx = messages.firstIndex(where: { $0.id == m.id }),
              var poll = messages[msgIdx].pollData,
              optionIndex >= 0 && optionIndex < poll.options.count else {
            return
        }

        while poll.counts.count < poll.options.count {
            poll.counts.append(0)
        }

        if poll.allowMultiple {
            if poll.myVotes.contains(optionIndex) {
                poll.myVotes.remove(optionIndex)
                poll.counts[optionIndex] = max(0, poll.counts[optionIndex] - 1)
            } else {
                poll.myVotes.insert(optionIndex)
                poll.counts[optionIndex] += 1
            }
        } else {
            if poll.myVotes.contains(optionIndex) {
                // Already selected; keep selected or re-affirm vote
            } else {
                for prev in poll.myVotes where prev < poll.counts.count {
                    poll.counts[prev] = max(0, poll.counts[prev] - 1)
                }
                poll.myVotes = [optionIndex]
                poll.counts[optionIndex] += 1
            }
        }
        messages[msgIdx].pollData = poll
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        let msgKey = m.actionKey
        do {
            let res = try await DriverAPIClient.shared.post(
                "v1/messenger/polls/\(msgKey)/vote",
                body: ["option_index": optionIndex, "option": optionText]
            )
            if let updated = DriverChatPollData.parse(dict: res, type: "poll", body: m.body) {
                if let currentIdx = messages.firstIndex(where: { $0.id == m.id }) {
                    messages[currentIdx].pollData = updated
                }
            }
        } catch {
            threadErrorBanner = "Could not record poll vote: \(error.localizedDescription)"
            await loadMessages(showSpinner: false)
        }
    }

    private func uploadRecordedVoiceNote(data: Data, duration: Int) async {
        guard !data.isEmpty else { return }
        if isPeerBlocked {
            threadErrorBanner = "Unblock this contact before sending a voice note."
            return
        }
        isSending = true
        defer { isSending = false }

        guard await ensureConversationResolved() else {
            threadErrorBanner = "Unable to open chat thread right now. Please retry."
            return
        }

        let label = "🎤 Voice Message (\(String(format: "%d:%02d", duration / 60, duration % 60)))"
        let filename = "driver_vn_\(Int(Date().timeIntervalSince1970)).m4a"
        let fields: [String: String] = [
            "type": "audio",
            "message": label,
            "body": label,
            "duration": "\(duration)"
        ]

        var uploaded = false
        let idToTry = resolvedConvId > 0 ? "\(resolvedConvId)" : (Int(resolvedUuid) != nil ? resolvedUuid : "")
        if !idToTry.isEmpty {
            if (try? await DriverAPIClient.shared.uploadMultipart(
                "v1/chat/conversations/\(idToTry)/messages",
                fields: fields,
                fileField: "attachments[]",
                fileName: filename,
                mimeType: "audio/m4a",
                fileData: data
            )) != nil {
                uploaded = true
            }
        }
        if !uploaded && !resolvedUuid.isEmpty {
            if (try? await DriverAPIClient.shared.uploadMultipart(
                "messenger/conversations/\(resolvedUuid)/messages",
                fields: fields,
                fileField: "file",
                fileName: filename,
                mimeType: "audio/m4a",
                fileData: data
            )) != nil {
                uploaded = true
            }
        }
        if !uploaded {
            threadErrorBanner = "Voice note upload failed. Please check your connection."
        }
        await loadMessages(showSpinner: false)
    }

    private func sendLiveLocationPin() async {
        guard !isPeerBlocked else {
            threadErrorBanner = "Unblock this contact before sharing location."
            return
        }
        guard await ensureConversationResolved() else {
            threadErrorBanner = "Unable to resolve chat thread for location sharing."
            return
        }

        if DriverLocationTracker.shared.lastCoordinate == nil {
            DriverLocationTracker.shared.requestPermissionWithDisclosure()
        }
        guard let coord = DriverLocationTracker.shared.lastCoordinate else {
            threadErrorBanner = "Waiting for GPS fix. Please ensure Location is enabled."
            return
        }

        let mapsLink = String(format: "📍 Live Dispatch Location: https://maps.google.com/?q=%.6f,%.6f", coord.latitude, coord.longitude)
        let optimistic = DriverChatMessageItem(
            id: Int.random(in: 900000...999999),
            senderId: auth.user?.id ?? session.userId,
            senderName: auth.user?.name ?? "Driver",
            body: mapsLink,
            type: "location",
            mediaUrl: "",
            time: "Just now",
            dateHeaderLabel: "Today",
            createdTimestamp: Date().timeIntervalSince1970,
            isMe: true,
            deliveryStatus: "sent",
            reactions: [],
            replyToSnippet: "",
            isStarred: false,
            latitude: coord.latitude,
            longitude: coord.longitude
        )
        messages.append(optimistic)

        if !resolvedUuid.isEmpty {
            _ = try? await DriverAPIClient.shared.post("messenger/conversations/\(resolvedUuid)/live-location", body: [
                "lat": coord.latitude,
                "lng": coord.longitude,
                "latitude": coord.latitude,
                "longitude": coord.longitude,
                "duration_minutes": 30
            ])
        }

        let locPayload: [String: Any] = [
            "type": "location",
            "body": mapsLink,
            "message": mapsLink,
            "lat": coord.latitude,
            "lng": coord.longitude,
            "latitude": coord.latitude,
            "longitude": coord.longitude
        ]
        let idToTry = resolvedConvId > 0 ? "\(resolvedConvId)" : (Int(resolvedUuid) != nil ? resolvedUuid : "")
        var sent = false
        var lastError: Error?
        if !idToTry.isEmpty {
            do {
                _ = try await DriverAPIClient.shared.post("v1/chat/conversations/\(idToTry)/messages", body: locPayload)
                sent = true
            } catch {
                lastError = error
            }
        }
        if !sent && !resolvedUuid.isEmpty {
            do {
                _ = try await DriverAPIClient.shared.post("messenger/conversations/\(resolvedUuid)/messages", body: locPayload)
                sent = true
            } catch {
                lastError = error
            }
        }
        if !sent {
            messages.removeAll { $0.id == optimistic.id }
            threadErrorBanner = lastError?.localizedDescription ?? "Live location could not be sent. Please check your connection."
        } else {
            threadErrorBanner = nil
        }
        await loadMessages(showSpinner: false)
    }

    private func sendDocumentAttachment(fileUrl: URL) async {
        let accessed = fileUrl.startAccessingSecurityScopedResource()
        defer { if accessed { fileUrl.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: fileUrl) else { return }
        let filename = fileUrl.lastPathComponent
        isSending = true
        defer { isSending = false }
        guard await ensureConversationResolved() else {
            threadErrorBanner = "Unable to open chat thread right now. Please retry."
            return
        }
        let idToTry = resolvedConvId > 0 ? "\(resolvedConvId)" : (Int(resolvedUuid) != nil ? resolvedUuid : "")
        var uploaded = false
        if !idToTry.isEmpty {
            if (try? await DriverAPIClient.shared.uploadMultipart(
                "v1/chat/conversations/\(idToTry)/messages",
                fields: ["type": "file", "message": "📄 \(filename)", "body": "📄 \(filename)"],
                fileField: "attachments[]",
                fileName: filename,
                mimeType: "application/octet-stream",
                fileData: data
            )) != nil {
                uploaded = true
            }
        }
        if !uploaded && !resolvedUuid.isEmpty {
            _ = try? await DriverAPIClient.shared.uploadMultipart(
                "messenger/conversations/\(resolvedUuid)/messages",
                fields: ["type": "file", "body": "📄 \(filename)", "message": "📄 \(filename)"],
                fileField: "file",
                fileName: filename,
                mimeType: "application/octet-stream",
                fileData: data
            )
        }
        await loadMessages(showSpinner: false)
    }

    private func sendCapturedCameraMedia(_ media: DriverCapturedMedia) async {
        switch media {
        case .photo(let data):
            await sendImageAttachment(data: data)
        case .video(_, let data):
            await sendVideoAttachment(data: data)
        }
    }

    private func sendVideoAttachment(data: Data) async {
        isSending = true
        defer { isSending = false }
        guard await ensureConversationResolved() else {
            threadErrorBanner = "Unable to open chat thread right now. Please retry."
            return
        }
        let viewOnce = isViewOnceMode
        isViewOnceMode = false
        var fields: [String: String] = ["type": "video", "message": "🎬 Video", "body": "🎬 Video"]
        if viewOnce { fields["is_view_once"] = "1" }
        let idToTry = resolvedConvId > 0 ? "\(resolvedConvId)" : (Int(resolvedUuid) != nil ? resolvedUuid : "")
        var uploaded = false
        if !idToTry.isEmpty {
            if (try? await DriverAPIClient.shared.uploadMultipart(
                "v1/chat/conversations/\(idToTry)/messages",
                fields: fields,
                fileField: "attachments[]",
                fileName: "driver_chat_\(Int(Date().timeIntervalSince1970)).mp4",
                mimeType: "video/mp4",
                fileData: data
            )) != nil {
                uploaded = true
            }
        }
        if !uploaded && !resolvedUuid.isEmpty {
            _ = try? await DriverAPIClient.shared.uploadMultipart(
                "messenger/conversations/\(resolvedUuid)/messages",
                fields: fields,
                fileField: "file",
                fileName: "driver_chat_\(Int(Date().timeIntervalSince1970)).mp4",
                mimeType: "video/mp4",
                fileData: data
            )
        }
        await loadMessages(showSpinner: false)
    }

    private func sendImageAttachment(data: Data) async {
        isSending = true
        defer { isSending = false }
        guard await ensureConversationResolved() else {
            threadErrorBanner = "Unable to open chat thread right now. Please retry."
            return
        }
        let viewOnce = isViewOnceMode
        isViewOnceMode = false
        var fields: [String: String] = ["type": "image", "message": "📷 Photo", "body": "📷 Photo"]
        if viewOnce { fields["is_view_once"] = "1" }
        let idToTry = resolvedConvId > 0 ? "\(resolvedConvId)" : (Int(resolvedUuid) != nil ? resolvedUuid : "")
        var uploaded = false
        if !idToTry.isEmpty {
            if (try? await DriverAPIClient.shared.uploadMultipart(
                "v1/chat/conversations/\(idToTry)/messages",
                fields: fields,
                fileField: "attachments[]",
                fileName: "driver_chat_\(Int(Date().timeIntervalSince1970)).jpg",
                mimeType: "image/jpeg",
                fileData: data
            )) != nil {
                uploaded = true
            }
        }
        if !uploaded && !resolvedUuid.isEmpty {
            _ = try? await DriverAPIClient.shared.uploadMultipart(
                "messenger/conversations/\(resolvedUuid)/messages",
                fields: fields,
                fileField: "file",
                fileName: "driver_chat_\(Int(Date().timeIntervalSince1970)).jpg",
                mimeType: "image/jpeg",
                fileData: data
            )
        }
        await loadMessages(showSpinner: false)
    }

    private func markAsRead() async {
        guard resolvedConvId > 0 || !resolvedUuid.isEmpty else { return }
        if !resolvedUuid.isEmpty {
            _ = try? await DriverAPIClient.shared.post("messenger/conversations/\(resolvedUuid)/delivered")
            var body: [String: Any] = ["conversation_uuid": resolvedUuid]
            if resolvedConvId > 0 { body["conversation_id"] = resolvedConvId }
            if (try? await DriverAPIClient.shared.post("messenger/read", body: body)) == nil {
                _ = try? await DriverAPIClient.shared.post("messenger/conversations/\(resolvedUuid)/read")
            }
        } else if resolvedConvId > 0 {
            _ = try? await DriverAPIClient.shared.post("messenger/read", body: ["conversation_id": resolvedConvId])
        }
    }

    private func toggleStarMessage(_ m: DriverChatMessageItem) async {
        let nextStar = !m.isStarred
        if let idx = messages.firstIndex(where: { $0.id == m.id }) {
            messages[idx].isStarred = nextStar
        }
        var localKeys = Set(UserDefaults.standard.stringArray(forKey: "driver_starred_msg_keys") ?? [])
        if nextStar {
            localKeys.insert(m.actionKey)
        } else {
            localKeys.remove(m.actionKey)
        }
        UserDefaults.standard.set(Array(localKeys), forKey: "driver_starred_msg_keys")

        // Maintain local Starred Messages cache for offline / instant display
        var cachedPayloads: [[String: Any]] = []
        if let existingData = UserDefaults.standard.data(forKey: "driver_starred_msg_payloads"),
           let arr = (try? JSONSerialization.jsonObject(with: existingData)) as? [[String: Any]] {
            cachedPayloads = arr
        }
        cachedPayloads.removeAll {
            ($0["message_uuid"] as? String) == m.actionKey || ($0["key"] as? String) == m.actionKey
        }
        if nextStar {
            let isoNow = ISO8601DateFormatter().string(from: Date())
            let createdIso = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: m.createdTimestamp))
            let convTitle = lockedPeerTitle.isEmpty ? peerTitle : lockedPeerTitle
            cachedPayloads.insert([
                "message_uuid": m.actionKey,
                "key": m.actionKey,
                "type": m.type,
                "body": m.body,
                "media_url": m.mediaUrl,
                "created_at": createdIso,
                "starred_at": isoNow,
                "conversation_uuid": resolvedUuid.isEmpty ? conversationUuid : resolvedUuid,
                "conversation_title": convTitle
            ], at: 0)
        }
        if let encoded = try? JSONSerialization.data(withJSONObject: cachedPayloads) {
            UserDefaults.standard.set(encoded, forKey: "driver_starred_msg_payloads")
        }

        do {
            _ = try await DriverAPIClient.shared.post("v1/messenger/messages/\(m.actionKey)/star", body: ["starred": nextStar])
        } catch {
            if !resolvedUuid.isEmpty {
                _ = try? await DriverAPIClient.shared.post("messenger/conversations/\(resolvedUuid)/messages/\(m.actionKey)/star", body: ["starred": nextStar])
            } else {
                _ = try? await DriverAPIClient.shared.post("messenger/messages/\(m.actionKey)/star", body: ["starred": nextStar])
            }
        }
    }

    private func reactToMessage(_ m: DriverChatMessageItem, emoji: String) async {
        if let idx = messages.firstIndex(where: { $0.id == m.id }) {
            if !messages[idx].reactions.contains(emoji) {
                messages[idx].reactions.append(emoji)
            }
        }
        _ = try? await DriverAPIClient.shared.post("messenger/messages/\(m.actionKey)/react", body: ["emoji": emoji, "reaction": emoji])
    }

    private func deleteMessageForMe(_ m: DriverChatMessageItem) async {
        deletedForMeKeys.insert(m.actionKey)
        deletedForMeKeys.insert("\(m.id)")
        UserDefaults.standard.set(Array(deletedForMeKeys), forKey: "driver_deleted_for_me_msg_ids")
        if !resolvedUuid.isEmpty {
            _ = try? await DriverAPIClient.shared.post(
                "messenger/conversations/\(resolvedUuid)/messages/\(m.actionKey)/delete",
                body: ["scope": "me"]
            )
        }
    }

    private func deleteMessageForEveryone(_ m: DriverChatMessageItem) async {
        messages.removeAll { $0.id == m.id }
        _ = try? await DriverAPIClient.shared.delete("messenger/messages/\(m.actionKey)")
        if !resolvedUuid.isEmpty {
            _ = try? await DriverAPIClient.shared.post(
                "messenger/conversations/\(resolvedUuid)/messages/\(m.actionKey)/delete",
                body: ["scope": "everyone"]
            )
        }
    }

    private func startCall(isVideo: Bool) async {
        _ = await ensureConversationResolved()
        let displayPeer = lockedPeerTitle.isEmpty ? peerTitle : lockedPeerTitle
        let targetPeerUid = resolvedPeerUserId > 0 ? resolvedPeerUserId : peerUserId
        await DriverVoipCallManager.shared.startOutgoingCall(
            peerUserId: targetPeerUid,
            peerName: displayPeer,
            peerAvatar: peerAvatar,
            conversationId: resolvedConvId,
            conversationUuid: resolvedUuid,
            orderId: orderId,
            isVideo: isVideo
        )
    }
}

// MARK: - Supporting Driver Chat Sheets (LOCK-140 Privacy + Instant Contacts + Add Contact + Smart Invite)

struct DriverInviteCandidate: Identifiable {
    let id = UUID()
    let name: String
    let phone: String
}

struct DriverNewChatContactSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onSelectConversation: (DriverConversation) -> Void
    @State private var teamContacts: [[String: Any]] = []
    @State private var localPhoneContacts: [[String: String]] = []
    @State private var searchText = ""
    @State private var isLoading = true
    @State private var isOpening = false
    @State private var isSyncing = false
    @State private var showAddContactSheet = false
    @State private var showContactsDisclosureSheet = false
    @State private var showContactsPrivacySheet = false
    @State private var showContactsDeniedSettingsAlert = false
    @State private var disclosureHandledAction = false
    @State private var activeInviteCandidate: DriverInviteCandidate? = nil

    private let blockedCustomerRoles: Set<String> = [
        "customer", "client", "user", "buyer", "member", "vip member", "vip_member", "guest"
    ]

    // Filter out any customer contacts (LOCK-140) + 9-digit deduplication
    private var allowedTeamContacts: [[String: Any]] {
        var map: [String: [String: Any]] = [:]
        var noPhone: [[String: Any]] = []
        for c in teamContacts {
            let role = c.string("role").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if blockedCustomerRoles.contains(role) { continue }
            let uid = c.int("id") > 0 ? c.int("id") : c.int("user_id")
            guard uid > 0 else { continue }
            let rawPhone = c.string("phone", fallback: c.string("mobile")).filter { $0.isNumber }
            let key = rawPhone.count >= 9 ? String(rawPhone.suffix(9)) : (rawPhone.isEmpty ? "uid_\(uid)" : rawPhone)
            if key.hasPrefix("uid_") {
                noPhone.append(c)
            } else if map[key] == nil {
                map[key] = c
            }
        }
        let combined = Array(map.values) + noPhone
        if searchText.isEmpty { return combined }
        return combined.filter {
            $0.string("name").localizedCaseInsensitiveContains(searchText) ||
            $0.string("role").localizedCaseInsensitiveContains(searchText) ||
            $0.string("phone").localizedCaseInsensitiveContains(searchText)
        }
    }

    private var unmatchedLocalContacts: [[String: String]] {
        var matchedSuffixes = Set<String>()
        for c in teamContacts {
            let digits = c.string("phone", fallback: c.string("mobile")).filter { $0.isNumber }
            if digits.count >= 9 {
                matchedSuffixes.insert(String(digits.suffix(9)))
            }
        }
        return localPhoneContacts.filter { item in
            let name = item["name"] ?? ""
            let phone = item["phone"] ?? ""
            let digits = phone.filter { $0.isNumber }
            if digits.count >= 9 && matchedSuffixes.contains(String(digits.suffix(9))) {
                return false
            }
            if searchText.isEmpty { return true }
            return name.localizedCaseInsensitiveContains(searchText) || phone.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(DriverTheme.textMuted)
                    TextField("Search specialists, fleet drivers, dispatch, phone...", text: $searchText)
                        .foregroundStyle(DriverTheme.ink)
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(DriverTheme.textMuted)
                        }
                    }
                }
                .padding(12)
                .background(DriverTheme.surface)
                .clipShape(Capsule())
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                if isLoading && allowedTeamContacts.isEmpty && unmatchedLocalContacts.isEmpty {
                    Spacer()
                    ProgressView().tint(DriverTheme.teal)
                    Spacer()
                } else if allowedTeamContacts.isEmpty && unmatchedLocalContacts.isEmpty {
                    Spacer()
                    VStack(spacing: 12) {
                        Image(systemName: "person.crop.circle.badge.plus")
                            .font(.system(size: 40))
                            .foregroundStyle(DriverTheme.textMuted)
                        Text("No contacts found")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(DriverTheme.ink)
                        if DriverContactAutoObserver.shared.isPermissionDeniedOrRestricted {
                            Button {
                                if let url = URL(string: UIApplication.openSettingsURLString) {
                                    UIApplication.shared.open(url)
                                }
                            } label: {
                                Label("Open iOS Settings", systemImage: "gearshape.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 9)
                                    .background(DriverPalette.navBlue)
                                    .clipShape(Capsule())
                            }
                        }
                        Button {
                            showAddContactSheet = true
                        } label: {
                            Label("+ Add Team Contact", systemImage: "plus")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 9)
                                .background(DriverTheme.teal)
                                .clipShape(Capsule())
                        }
                    }
                    Spacer()
                } else {
                    List {
                        if !allowedTeamContacts.isEmpty {
                            Section {
                                ForEach(driverStableRows(allowedTeamContacts) { person in
                                    let uid = person.int("id") > 0 ? person.int("id") : person.int("user_id")
                                    return uid > 0 ? "\(uid)" : person.string("phone", fallback: person.string("name"))
                                }) { row in
                                    let person = row.element
                                    let uid = person.int("id") > 0 ? person.int("id") : person.int("user_id")
                                    let name = person.string("name", fallback: "Salon Expert")
                                    let role = person.string("role", fallback: person.string("designation", fallback: "Salon Specialist"))
                                    let phone = person.string("phone")
                                    let avatar = person.string("avatar", fallback: person.string("image"))

                                    Button {
                                        guard !isOpening else { return }
                                        isOpening = true
                                        Task {
                                            let conv = await DriverChatResolution.resolveUserConversation(
                                                userId: uid,
                                                fallbackTitle: name,
                                                fallbackPhone: phone
                                            )
                                            isOpening = false
                                            dismiss()
                                            onSelectConversation(conv)
                                        }
                                    } label: {
                                        HStack(spacing: 12) {
                                            DriverAvatarView(url: avatar, name: name, size: 42)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(name)
                                                    .font(.subheadline.weight(.bold))
                                                    .foregroundStyle(DriverTheme.ink)
                                                Text(role.capitalized)
                                                    .font(.caption)
                                                    .foregroundStyle(DriverTheme.teal)
                                            }
                                            Spacer()
                                            Image(systemName: "bubble.right.fill")
                                                .foregroundStyle(DriverTheme.teal)
                                        }
                                        .padding(.vertical, 3)
                                    }
                                    .listRowBackground(DriverTheme.surface)
                                }
                            } header: {
                                Text("ON LIPSLAY TEAM (\(allowedTeamContacts.count))")
                                    .font(.caption2.weight(.heavy))
                                    .foregroundStyle(DriverTheme.emerald)
                            }
                        }

                        if !unmatchedLocalContacts.isEmpty {
                            Section {
                                ForEach(driverStableRows(unmatchedLocalContacts) { localItem in
                                    "\(localItem["phone"] ?? "")_\(localItem["name"] ?? "")"
                                }) { row in
                                    let localItem = row.element
                                    let cName = localItem["name"] ?? "Contact"
                                    let cPhone = localItem["phone"] ?? ""
                                    HStack(spacing: 12) {
                                        DriverAvatarView(url: nil, name: cName, size: 40)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(cName)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(DriverTheme.ink)
                                            Text(cPhone)
                                                .font(.caption)
                                                .foregroundStyle(DriverTheme.textMuted)
                                        }
                                        Spacer()
                                        Button {
                                            activeInviteCandidate = DriverInviteCandidate(name: cName, phone: cPhone)
                                        } label: {
                                            Text("Invite")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 6)
                                                .background(DriverTheme.emerald)
                                                .clipShape(Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.vertical, 2)
                                    .listRowBackground(DriverTheme.surface)
                                }
                            } header: {
                                Text("INVITE FROM DEVICE CONTACTS (\(unmatchedLocalContacts.count))")
                                    .font(.caption2.weight(.heavy))
                                    .foregroundStyle(DriverTheme.textMuted)
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(DriverTheme.background.ignoresSafeArea())
            .navigationTitle("Team Contacts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(DriverTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 12) {
                        Button {
                            let status = CNContactStore.authorizationStatus(for: .contacts)
                            if status == .notDetermined && !DriverContactSyncService.hasAffirmativeConsent {
                                showContactsDisclosureSheet = true
                            } else if status == .denied || status == .restricted {
                                showContactsDeniedSettingsAlert = true
                            } else if DriverContactAutoObserver.shared.isPermissionGranted {
                                showContactsPrivacySheet = true
                            } else {
                                Task {
                                    isSyncing = true
                                    let granted = await DriverContactAutoObserver.shared.requestAccessAndRefresh()
                                    if granted {
                                        let local = await DriverContactSyncService.loadLocalDeviceContactsImmediately()
                                        localPhoneContacts = local
                                        let synced = await DriverContactSyncService.syncDeviceContactsIfPermitted(preloadedLocal: local)
                                        teamContacts.append(contentsOf: synced)
                                    } else if DriverContactAutoObserver.shared.isPermissionDeniedOrRestricted {
                                        showContactsDeniedSettingsAlert = true
                                    }
                                    isSyncing = false
                                }
                            }
                        } label: {
                            let isDenied = CNContactStore.authorizationStatus(for: .contacts) == .denied || CNContactStore.authorizationStatus(for: .contacts) == .restricted
                            let labelText = isSyncing
                                ? "Finding people you know..."
                                : (DriverContactAutoObserver.shared.isPermissionGranted ? "Connected" : (isDenied ? "Open iOS Settings" : "Continue & Allow Contacts"))
                            Text(labelText)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(DriverContactAutoObserver.shared.isPermissionGranted ? DriverTheme.emerald : DriverTheme.teal)
                        }

                        Button {
                            showAddContactSheet = true
                        } label: {
                            Label("Add", systemImage: "person.badge.plus")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(DriverTheme.emerald)
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
            .sheet(isPresented: $showContactsDisclosureSheet) {
                DriverContactsDisclosureSheet(
                    onAllow: {
                        disclosureHandledAction = true
                        showContactsDisclosureSheet = false
                        Task {
                            let granted = await DriverContactAutoObserver.shared.requestAccessAndRefresh()
                            if granted {
                                isSyncing = true
                                let local = await DriverContactSyncService.loadLocalDeviceContactsImmediately()
                                localPhoneContacts = local
                                let synced = await DriverContactSyncService.syncDeviceContactsIfPermitted(preloadedLocal: local)
                                teamContacts.append(contentsOf: synced)
                                isSyncing = false
                            } else if DriverContactAutoObserver.shared.isPermissionDeniedOrRestricted {
                                showContactsDeniedSettingsAlert = true
                            }
                        }
                    },
                    onSkip: {
                        disclosureHandledAction = true
                        DriverContactSyncService.snoozeDisclosure72h()
                        showContactsDisclosureSheet = false
                    },
                    onOpenPrivacySettings: {
                        disclosureHandledAction = true
                        showContactsDisclosureSheet = false
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 250_000_000)
                            showContactsPrivacySheet = true
                        }
                    }
                )
            }
            .onChange(of: showContactsDisclosureSheet) { _, isPresented in
                if isPresented {
                    disclosureHandledAction = false
                } else if !disclosureHandledAction {
                    DriverContactSyncService.snoozeDisclosure72h()
                }
            }
            .alert("Contacts Access Disabled", isPresented: $showContactsDeniedSettingsAlert) {
                Button("Open iOS Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                Button("Not Now", role: .cancel) {}
            } message: {
                Text("Contacts permission is turned off in iOS Settings. Open iOS Settings to enable Contacts access for dispatch and fleet team matching.")
            }
            .sheet(isPresented: $showContactsPrivacySheet) {
                DriverContactsPrivacySettingsSheet()
            }
            .sheet(isPresented: $showAddContactSheet) {
                DriverAddContactSheet { matchedTeamDict, localSaved in
                    if let matchedTeamDict {
                        teamContacts.insert(matchedTeamDict, at: 0)
                    } else if let localSaved {
                        localPhoneContacts.insert(localSaved, at: 0)
                    }
                }
            }
            .sheet(item: $activeInviteCandidate) { candidate in
                DriverSmartInviteSheet(candidate: candidate)
            }
            .task {
                isLoading = true
                let status = CNContactStore.authorizationStatus(for: .contacts)
                if status == .notDetermined
                    && !DriverContactSyncService.hasAffirmativeConsent
                    && !DriverContactSyncService.isDisclosureSnoozed
                {
                    showContactsDisclosureSheet = true
                }
                // 1) Instant local phonebook display (zero network wait!)
                let immediateLocal = await DriverContactSyncService.loadLocalDeviceContactsImmediately()
                if !immediateLocal.isEmpty {
                    localPhoneContacts = immediateLocal
                    isLoading = false
                }

                // 2) Load server team directory
                if let res = try? await DriverAPIClient.shared.get("v1/chat/contacts") {
                    teamContacts = res.dictArray("data").isEmpty ? res.dictArray("contacts") : res.dictArray("data")
                }
                if teamContacts.isEmpty, let res = try? await DriverAPIClient.shared.get("messenger/contacts") {
                    teamContacts = res.dictArray("contacts").isEmpty ? res.dictArray("data") : res.dictArray("contacts")
                }
                isLoading = false

                // 3) Background progressive batch sync
                if !immediateLocal.isEmpty {
                    isSyncing = true
                    let synced = await DriverContactSyncService.syncDeviceContactsIfPermitted(preloadedLocal: immediateLocal)
                    if !synced.isEmpty {
                        teamContacts.append(contentsOf: synced)
                    }
                    isSyncing = false
                }
            }
        }
    }
}

struct DriverContactsDisclosureSheet: View {
    let onAllow: () -> Void
    let onSkip: () -> Void
    var onOpenPrivacySettings: (() -> Void)? = nil

    private let bullets = [
        "Instant call & chat with dispatch and assigned specialists",
        "Faster pickup/drop coordination",
        "Stay connected on active shifts"
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Spacer()
                ZStack {
                    Circle()
                        .fill(DriverTheme.teal.opacity(0.16))
                        .frame(width: 72, height: 72)
                    Image(systemName: "person.crop.circle.badge.plus")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(DriverTheme.teal)
                }

                Text("Connect with Dispatch & Team")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(DriverTheme.ink)
                    .multilineTextAlignment(.center)

                Text("To easily message and call assigned specialists and dispatch on Lipslay, allow access to your contacts.")
                    .font(.subheadline)
                    .foregroundStyle(DriverTheme.textMuted)
                    .multilineTextAlignment(.center)

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(bullets, id: \.self) { bullet in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(DriverTheme.emerald)
                            Text(bullet)
                                .font(.caption)
                                .foregroundStyle(DriverTheme.ink)
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DriverTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                Text("With your permission, Lipslay securely encrypts and uploads contact names and phone numbers over HTTPS to lipslay.ae to match people you know, enable in-app messaging/calling, and power referral invites you choose to send. Contacts are never sold or shown publicly, and you can turn off Contacts access or delete saved contacts anytime in Privacy Settings.")
                    .font(.caption2)
                    .foregroundStyle(DriverTheme.textMuted)
                    .multilineTextAlignment(.center)

                Button {
                    onAllow()
                } label: {
                    Text("Continue & Allow Contacts")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(DriverTheme.teal)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)

                Button("Not Now") {
                    onSkip()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(DriverTheme.textMuted)

                if let onOpenPrivacySettings {
                    Button {
                        onOpenPrivacySettings()
                    } label: {
                        Label("Contacts & Privacy Settings", systemImage: "lock.shield.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(DriverTheme.teal)
                    }
                }

                Spacer()
            }
            .padding(24)
            .background(DriverTheme.background.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - `+ Add Contact` Sheet (`CNContactStore` Save + `POST /v1/messenger/contacts/check-single`)

struct DriverAddContactSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onSaved: ([String: Any]?, [String: String]?) -> Void

    @State private var firstName = ""
    @State private var lastName = ""
    @State private var phone = "+971"
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                if let err = errorMessage {
                    Text(err)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DriverPalette.danger)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                TextField("First Name", text: $firstName)
                    .padding(12)
                    .background(DriverTheme.surface)
                    .foregroundStyle(DriverTheme.ink)
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                TextField("Last Name (Optional)", text: $lastName)
                    .padding(12)
                    .background(DriverTheme.surface)
                    .foregroundStyle(DriverTheme.ink)
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                TextField("Phone Number (+971 50...)", text: $phone)
                    .keyboardType(.phonePad)
                    .padding(12)
                    .background(DriverTheme.surface)
                    .foregroundStyle(DriverTheme.ink)
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                let isAddDisabled = firstName.trimmingCharacters(in: .whitespaces).isEmpty || phone.count < 8
                Button {
                    Task { await saveContactAndCheck() }
                } label: {
                    Text(isSaving ? "Saving & Checking..." : "Save Contact")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(isAddDisabled ? DriverTheme.ink : .white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(isAddDisabled ? DriverTheme.surfaceElevated : DriverTheme.teal)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .disabled(isAddDisabled || isSaving)

                Spacer()
            }
            .padding(20)
            .background(DriverTheme.background.ignoresSafeArea())
            .navigationTitle("Add Team Contact")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(DriverTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func saveContactAndCheck() async {
        let normalizedPhone = DriverPhoneNormalizer.normalize(phone)
        let fullName = "\(firstName) \(lastName)".trimmingCharacters(in: .whitespacesAndNewlines)
        isSaving = true
        defer { isSaving = false }

        // Save to device address book if permitted
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .authorized {
            let mutable = CNMutableContact()
            mutable.givenName = firstName.trimmingCharacters(in: .whitespacesAndNewlines)
            mutable.familyName = lastName.trimmingCharacters(in: .whitespacesAndNewlines)
            mutable.phoneNumbers = [CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: normalizedPhone))]
            let saveReq = CNSaveRequest()
            saveReq.add(mutable, toContainerWithIdentifier: nil)
            try? CNContactStore().execute(saveReq)
        }

        // Single-contact directory lookup (`LOCK-140` guarded)
        if let res = try? await DriverAPIClient.shared.post("v1/messenger/contacts/check-single", body: [
            "phone": normalizedPhone,
            "name": fullName,
            "app_type": "driver",
            "app_source": "driver_app"
        ]) {
            let match = res.dict("match") ?? res.dict("user") ?? res.dict("data")
            if let match, match.int("id") > 0 {
                let role = match.string("role").lowercased()
                if !["customer", "client", "user", "buyer", "member", "vip member"].contains(role) {
                    onSaved(match, nil)
                    dismiss()
                    return
                } else {
                    errorMessage = "Customer accounts are isolated from Driver Messenger for privacy."
                    return
                }
            }
        }

        onSaved(nil, ["name": fullName.isEmpty ? normalizedPhone : fullName, "phone": normalizedPhone])
        dismiss()
    }
}

// MARK: - Smart Invite Sheet (WhatsApp + SMS + Native Share + Referral Invite Logging)

struct DriverSmartInviteSheet: View {
    let candidate: DriverInviteCandidate
    @Environment(\.dismiss) private var dismiss

    private var referralCode: String {
        let saved = UserDefaults.standard.string(forKey: "driver_referral_code") ?? ""
        if !saved.isEmpty { return saved }
        let uid = DriverSessionStore.shared.userId
        return uid > 0 ? "LIPSLAY\(uid)" : "LIPSLAYUAE"
    }

    private var inviteMessage: String {
        "Join our Lipslay UAE Fleet & Specialist Dispatch network! Download Lipslay Partner and use code \(referralCode): https://lipslay.ae/r/\(referralCode)"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                DriverAvatarView(url: nil, name: candidate.name, size: 72)
                Text("Invite \(candidate.name)")
                    .font(.headline.bold())
                    .foregroundStyle(DriverTheme.ink)
                Text(candidate.phone)
                    .font(.subheadline)
                    .foregroundStyle(DriverTheme.textMuted)

                Text(inviteMessage)
                    .font(.caption)
                    .foregroundStyle(DriverTheme.ink.opacity(0.9))
                    .padding(14)
                    .background(DriverTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                Button {
                    logInvite(channel: "whatsapp")
                    let encoded = inviteMessage.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                    let digits = candidate.phone.filter { $0.isNumber }
                    if let waUrl = URL(string: "whatsapp://send?phone=\(digits)&text=\(encoded)"),
                       UIApplication.shared.canOpenURL(waUrl) {
                        UIApplication.shared.open(waUrl)
                    } else if let webWa = URL(string: "https://wa.me/\(digits)?text=\(encoded)") {
                        UIApplication.shared.open(webWa)
                    }
                    dismiss()
                } label: {
                    Label("Invite via WhatsApp", systemImage: "message.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(DriverTheme.emerald)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                Button {
                    logInvite(channel: "sms")
                    let encoded = inviteMessage.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                    if let smsUrl = URL(string: "sms:\(candidate.phone)?body=\(encoded)") {
                        UIApplication.shared.open(smsUrl)
                    }
                    dismiss()
                } label: {
                    Label("Invite via SMS", systemImage: "bubble.left.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(DriverTheme.teal)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                ShareLink(item: inviteMessage) {
                    Label("More Share Options", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(DriverTheme.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(DriverTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                Spacer()
            }
            .padding(20)
            .background(DriverTheme.background.ignoresSafeArea())
            .navigationTitle("Smart Partner Invite")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(DriverTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    private func logInvite(channel: String) {
        Task {
            _ = try? await DriverAPIClient.shared.post("v1/universal/referrals/log-invite", body: [
                "name": candidate.name,
                "phone": candidate.phone,
                "channel": channel,
                "app_source": "driver_app"
            ])
        }
    }
}

struct DriverNewGroupSheet: View {
    @Environment(\.dismiss) private var dismiss
    var isBroadcast: Bool = false
    let onGroupCreated: (DriverConversation) -> Void
    @State private var groupName = ""
    @State private var initialBroadcastText = ""
    @State private var memberSearch = ""
    @State private var rangeFrom = "1"
    @State private var rangeTo = "50"
    @State private var contacts: [[String: Any]] = []
    @State private var selectedUserIds: Set<Int> = []
    @State private var isSaving = false

    @State private var walletBalanceAed = "0.00"
    @State private var rechargeAmount = "100"
    @State private var activeCheckoutPurpose: DriverCheckoutPurpose? = nil
    @State private var statusBanner: String?
    @State private var errorBanner: String?

    private let broadcastPlans: [(id: String, title: String, orig: String, disc: String, badge: String)] = [
        ("boost_1k", "Starter Broadcast Boost (1,000 Credits)", "AED 49", "24.50", "STARTER · 🔥 50% OFF LIMITED OFFER"),
        ("boost_5k", "Growth Promo Campaign (5,000 Credits)", "AED 149", "74.50", "MOST POPULAR · 🔥 50% OFF LIMITED OFFER"),
        ("boost_25k", "Royal Enterprise Mega Blast (25,000 Credits)", "AED 499", "249.50", "ENTERPRISE VIP · 🔥 50% OFF LIMITED OFFER")
    ]

    private var filteredTeamContacts: [[String: Any]] {
        contacts.filter { person in
            let role = person.string("role").lowercased()
            guard !["customer", "client", "user", "buyer", "member", "vip member"].contains(role) else { return false }
            guard !memberSearch.isEmpty else { return true }
            return person.string("name").localizedCaseInsensitiveContains(memberSearch) ||
                person.string("phone").localizedCaseInsensitiveContains(memberSearch)
        }
    }

    private func refreshRealWalletBalance() async {
        if let res = try? await DriverApiClient.shared.get("/account/wallet") {
            let bal = res.double(
                "balance",
                fallback: res.double(
                    "wallet_balance",
                    fallback: res.object("wallet")?.double("balance") ?? DriverSessionStore.shared.walletBalance
                )
            )
            await MainActor.run {
                DriverSessionStore.shared.setWalletBalance(bal)
                walletBalanceAed = String(format: "%.2f", bal)
            }
        } else {
            await MainActor.run {
                walletBalanceAed = String(format: "%.2f", DriverSessionStore.shared.walletBalance)
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let err = errorBanner {
                        Text(err)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(DriverPalette.danger)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    if let banner = statusBanner {
                        Text(banner)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(DriverTheme.emerald)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    if isBroadcast {
                        let appleIapSdkEnabled = false
                        if appleIapSdkEnabled {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("📢 Broadcast & Promotion Studio")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(DriverTheme.ink)
                                    Spacer()
                                    Text("Wallet: AED \(walletBalanceAed)")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(DriverTheme.emerald)
                                }

                                HStack(spacing: 8) {
                                    TextField("Custom AED (10 - 50000)", text: $rechargeAmount)
                                        .keyboardType(.decimalPad)
                                        .padding(10)
                                        .background(DriverTheme.surfaceElevated)
                                        .foregroundStyle(DriverTheme.ink)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                    Button {
                                        let amt = Double(rechargeAmount.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
                                        guard amt >= 10 && amt <= 50000 else {
                                            errorBanner = "Please enter an amount between AED 10 and AED 50,000."
                                            return
                                        }
                                        errorBanner = nil
                                        activeCheckoutPurpose = .walletTopUp(amount: amt)
                                    } label: {
                                        Text("+ Top Up")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 10)
                                            .background(DriverTheme.emerald)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                    }
                                }

                                ForEach(broadcastPlans, id: \.id) { plan in
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(plan.badge)
                                            .font(.system(size: 9.5, weight: .heavy))
                                            .foregroundStyle(DriverPalette.amber)
                                        HStack {
                                            Text(plan.title).font(.caption.weight(.bold)).foregroundStyle(DriverTheme.ink)
                                            Spacer()
                                            Text(plan.orig).font(.caption2).strikethrough().foregroundStyle(DriverTheme.textMuted)
                                            Text("AED \(plan.disc)").font(.caption.weight(.heavy)).foregroundStyle(DriverTheme.emerald)
                                        }
                                        Button {
                                            errorBanner = nil
                                            activeCheckoutPurpose = .custom(
                                                title: plan.title,
                                                amount: Double(plan.disc) ?? 24.5,
                                                endpoint: "/v1/broadcast/purchase",
                                                payload: ["plan_id": plan.id]
                                            )
                                        } label: {
                                            Text("Activate 50% OFF — AED \(plan.disc)")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.white)
                                                .frame(maxWidth: .infinity)
                                                .padding(.vertical, 7)
                                                .background(DriverTheme.teal)
                                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                        }
                                    }
                                    .padding(10)
                                    .background(DriverTheme.surfaceElevated)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                }
                            }
                            .padding(12)
                            .background(DriverTheme.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Label("Fleet Broadcast Channel", systemImage: "megaphone.fill")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(DriverTheme.ink)
                                    Spacer()
                                    Text("ACTIVE")
                                        .font(.caption2.weight(.heavy))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(DriverTheme.emerald)
                                        .clipShape(Capsule())
                                }
                                Text("Broadcast dispatches reach selected fleet teammates & specialists simultaneously. Select recipients below to publish.")
                                    .font(.caption)
                                    .foregroundStyle(DriverTheme.textMuted)
                            }
                            .padding(12)
                            .background(DriverTheme.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                    }

                    TextField(isBroadcast ? "Broadcast Campaign Title" : "Dispatch Group Name", text: $groupName)
                        .padding(12)
                        .background(DriverTheme.surface)
                        .foregroundStyle(DriverTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    if isBroadcast {
                        TextField("Initial Broadcast Message (optional)…", text: $initialBroadcastText)
                            .padding(12)
                            .background(DriverTheme.surface)
                            .foregroundStyle(DriverTheme.ink)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }

                    TextField("Search members by name or phone…", text: $memberSearch)
                        .padding(10)
                        .background(DriverTheme.surface)
                        .foregroundStyle(DriverTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                    HStack(spacing: 6) {
                        Text("Range:").font(.caption).foregroundStyle(DriverTheme.textMuted)
                        TextField("From", text: $rangeFrom)
                            .keyboardType(.numberPad)
                            .frame(width: 48)
                            .padding(6)
                            .background(DriverTheme.surface)
                            .foregroundStyle(DriverTheme.ink)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        Text("to").font(.caption).foregroundStyle(DriverTheme.textMuted)
                        TextField("To", text: $rangeTo)
                            .keyboardType(.numberPad)
                            .frame(width: 48)
                            .padding(6)
                            .background(DriverTheme.surface)
                            .foregroundStyle(DriverTheme.ink)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        Button {
                            let f = max(1, Int(rangeFrom) ?? 1)
                            let t = max(f, Int(rangeTo) ?? 50)
                            for (idx, person) in filteredTeamContacts.enumerated() {
                                let pos = idx + 1
                                if pos >= f && pos <= t {
                                    let uid = person.int("id") > 0 ? person.int("id") : person.int("user_id")
                                    if uid > 0 { selectedUserIds.insert(uid) }
                                }
                            }
                        } label: {
                            Text("🔢 Select Range")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(DriverTheme.emerald)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        Spacer()
                    }

                    LazyVStack(spacing: 6) {
                        ForEach(driverStableRows(filteredTeamContacts) { person in
                            let uid = person.int("id") > 0 ? person.int("id") : person.int("user_id")
                            return uid > 0 ? "\(uid)" : person.string("phone", fallback: person.string("name"))
                        }) { row in
                            let person = row.element
                            let uid = person.int("id") > 0 ? person.int("id") : person.int("user_id")
                            let name = person.string("name", fallback: "Team Member")
                            let selected = selectedUserIds.contains(uid)
                            Button {
                                if selected { selectedUserIds.remove(uid) } else if uid > 0 { selectedUserIds.insert(uid) }
                            } label: {
                                HStack {
                                    DriverAvatarView(url: person.string("avatar"), name: name, size: 38)
                                    Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(DriverTheme.ink)
                                    Spacer()
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selected ? DriverTheme.teal : DriverTheme.textMuted)
                                }
                                .padding(8)
                                .background(DriverTheme.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }

                    Button {
                        Task {
                            let recipientList = Array(selectedUserIds)
                            if isBroadcast && recipientList.isEmpty {
                                errorBanner = "Please select at least 1 team recipient for your broadcast."
                                return
                            }
                            errorBanner = nil
                            isSaving = true
                            let endpoint = isBroadcast ? "messenger/broadcasts" : "messenger/groups"
                            var reqBody: [String: Any] = [
                                "title": groupName,
                                "name": groupName,
                                "is_broadcast": isBroadcast,
                                "recipient_ids": recipientList,
                                "member_ids": recipientList
                            ]
                            let trimmedInitial = initialBroadcastText.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmedInitial.isEmpty {
                                reqBody["body"] = trimmedInitial
                                reqBody["message"] = trimmedInitial
                            }
                            if let res = try? await DriverAPIClient.shared.post(endpoint, body: reqBody) {
                                let d = res.dict("broadcast") ?? res.dict("conversation") ?? res.dict("data") ?? res
                                let item = DriverConversation.parse(d)
                                if isBroadcast && !trimmedInitial.isEmpty && !item.uuid.isEmpty {
                                    _ = try? await DriverAPIClient.shared.post(
                                        "messenger/broadcasts/\(item.uuid)/send",
                                        body: ["body": trimmedInitial, "message": trimmedInitial, "type": "text"]
                                    )
                                }
                                isSaving = false
                                dismiss()
                                onGroupCreated(item)
                            } else {
                                isSaving = false
                                errorBanner = "Could not create \(isBroadcast ? "broadcast" : "group"). Please try again."
                            }
                        }
                    } label: {
                        Text(isSaving ? "Creating..." : "Create \(isBroadcast ? "Broadcast" : "Group") (\(selectedUserIds.count))")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(groupName.isEmpty ? DriverTheme.ink : .white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(groupName.isEmpty ? DriverTheme.surfaceElevated : DriverTheme.teal)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .disabled(groupName.isEmpty || isSaving)
                }
                .padding(16)
            }
            .background(DriverTheme.background.ignoresSafeArea())
            .navigationTitle(isBroadcast ? "Broadcast & Promotion Studio" : "Create Group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(DriverTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
            .sheet(item: $activeCheckoutPurpose) { purpose in
                DriverUniversalCheckoutSheet(purpose: purpose) {
                    statusBanner = "✅ \(purpose.title) completed!"
                    Task { await refreshRealWalletBalance() }
                }
                .environmentObject(DriverSessionStore.shared)
                .environment(DriverAuthStore.shared)
            }
            .task {
                walletBalanceAed = String(format: "%.2f", DriverSessionStore.shared.walletBalance)
                await refreshRealWalletBalance()
                if let res = try? await DriverAPIClient.shared.get("v1/chat/contacts") {
                    contacts = res.dictArray("data").isEmpty ? res.dictArray("contacts") : res.dictArray("data")
                }
            }
        }
    }
}

struct DriverCallHistorySheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var calls: [[String: Any]] = []
    @State private var isLoading = true
    @State private var selectedCallDetail: DriverCallDetailItem? = nil

    private let blockedTestNames: [String] = [
        "walk-in customer", "captain driver e2e", "mudasir e2e", "free caller nonbuyer",
        "lock113 sync customer", "customer 3", "test customer", "verification client"
    ]

    private var cleanCalls: [[String: Any]] {
        let myId = DriverSessionStore.shared.userId
        return calls.filter { c in
            let callerId = c.int("caller_id")
            let calleeId = c.int("callee_id")
            if callerId > 0 && callerId == calleeId { return false }
            if myId > 0 && callerId == myId && calleeId == myId { return false }
            let peerRole = c.string("peer_role", fallback: c.string("caller_role")).lowercased()
            if ["customer", "client", "user", "buyer"].contains(peerRole) { return false }
            let rawName = c.string("peer_name", fallback: c.string("callee_name", fallback: c.string("caller_name", fallback: c.string("title")))).lowercased()
            if blockedTestNames.contains(where: { rawName.contains($0) }) { return false }
            return true
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView().tint(DriverTheme.teal)
                } else if cleanCalls.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "phone.badge.clock")
                            .font(.system(size: 40))
                            .foregroundStyle(DriverTheme.textMuted)
                        Text("No recent calls")
                            .font(.subheadline)
                            .foregroundStyle(DriverTheme.textMuted)
                    }
                } else {
                    List {
                        ForEach(driverStableRows(cleanCalls) { c in
                            let cid = c.int("id") > 0 ? c.int("id") : c.int("call_id")
                            return cid > 0 ? "\(cid)" : "\(c.string("uuid"))_\(c.string("created_at"))"
                        }) { row in
                            let c = row.element
                            let rawName = c.string("peer_name", fallback: c.string("callee_name", fallback: c.string("caller_name", fallback: c.string("title", fallback: "Dispatch Call"))))
                            let displayName = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "google" ? "Dispatch Call" : rawName
                            let isVid = c.string("type").lowercased() == "video"
                            let myId = DriverSessionStore.shared.userId
                            let peerId = c.int("caller_id") == myId ? c.int("callee_id") : c.int("caller_id")
                            HStack(spacing: 12) {
                                Button {
                                    selectedCallDetail = DriverCallDetailItem(raw: c)
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: isVid ? "video.fill" : "phone.fill")
                                            .foregroundStyle(DriverTheme.teal)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(displayName)
                                                .font(.subheadline.weight(.bold))
                                                .foregroundStyle(DriverTheme.ink)
                                            Text("\(c.string("status", fallback: "Completed").capitalized) • \(c.string("created_at_human", fallback: c.string("created_at")))")
                                                .font(.caption)
                                                .foregroundStyle(DriverTheme.textMuted)
                                        }
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if peerId > 0 {
                                    Button {
                                        dismiss()
                                        Task { @MainActor in
                                            await DriverVoipCallManager.shared.startOutgoingCall(
                                                peerUserId: peerId,
                                                peerName: displayName,
                                                isVideo: isVid
                                            )
                                        }
                                    } label: {
                                        Image(systemName: isVid ? "video.circle.fill" : "phone.circle.fill")
                                            .font(.title2)
                                            .foregroundStyle(DriverTheme.emerald)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .listRowBackground(DriverTheme.surface)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .sheet(item: $selectedCallDetail) { item in
                DriverCallInfoDetailSheet(call: item.raw) { isVid, peerId, peerName in
                    selectedCallDetail = nil
                    dismiss()
                    if peerId > 0 {
                        Task { @MainActor in
                            await DriverVoipCallManager.shared.startOutgoingCall(
                                peerUserId: peerId,
                                peerName: peerName,
                                isVideo: isVid
                            )
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DriverTheme.background.ignoresSafeArea())
            .navigationTitle("Call Logs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(DriverTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !cleanCalls.isEmpty {
                        Button("Clear", role: .destructive) {
                            Task {
                                _ = try? await DriverAPIClient.shared.delete("messenger/call-history")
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
                if let res = try? await DriverAPIClient.shared.get("messenger/call-history") {
                    calls = res.dictArray("calls").isEmpty ? res.dictArray("data") : res.dictArray("calls")
                }
                isLoading = false
            }
        }
    }
}

struct DriverStoryComposerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onPosted: () -> Void
    @State private var caption = ""
    @State private var capturedMedia: DriverCapturedMedia?
    @State private var showCameraStudio = false
    @State private var isPosting = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DriverPalette.danger)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                Text("Post a 24h status update for your team & dispatch")
                    .font(.subheadline)
                    .foregroundStyle(DriverTheme.textMuted)
                    .multilineTextAlignment(.center)

                Button {
                    showCameraStudio = true
                } label: {
                    Label(capturedMedia == nil ? "Capture 0.5x–3x Photo / Video Status" : "Change Captured Media ✓", systemImage: "camera.aperture")
                        .font(.caption.bold())
                        .foregroundStyle(DriverTheme.ink)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(DriverTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                TextEditor(text: $caption)
                    .frame(height: 110)
                    .padding(10)
                    .scrollContentBackground(.hidden)
                    .background(DriverTheme.surface)
                    .foregroundStyle(DriverTheme.ink)
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                let isPostDisabled = caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && capturedMedia == nil
                Button {
                    Task {
                        errorMessage = nil
                        isPosting = true
                        do {
                            if let media = capturedMedia {
                                switch media {
                                case .photo(let data):
                                    _ = try await DriverAPIClient.shared.uploadMultipart(
                                        "stories",
                                        fields: ["type": "image", "caption": caption],
                                        fileField: "file",
                                        fileName: "story_\(Int(Date().timeIntervalSince1970)).jpg",
                                        mimeType: "image/jpeg",
                                        fileData: data
                                    )
                                case .video(_, let data):
                                    _ = try await DriverAPIClient.shared.uploadMultipart(
                                        "stories",
                                        fields: ["type": "video", "caption": caption],
                                        fileField: "file",
                                        fileName: "story_\(Int(Date().timeIntervalSince1970)).mp4",
                                        mimeType: "video/mp4",
                                        fileData: data
                                    )
                                }
                            } else {
                                _ = try await DriverAPIClient.shared.post("messenger/status", body: [
                                    "type": "text",
                                    "caption": caption,
                                    "text": caption,
                                    "bg_color": "#0EA5E9"
                                ])
                            }
                            isPosting = false
                            onPosted()
                            dismiss()
                        } catch {
                            isPosting = false
                            errorMessage = error.localizedDescription
                        }
                    }
                } label: {
                    Text(isPosting ? "Posting..." : "Post Status")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(isPostDisabled ? DriverTheme.ink : .white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(isPostDisabled ? DriverTheme.surfaceElevated : DriverTheme.teal)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .disabled(isPostDisabled || isPosting)

                Spacer()
            }
            .padding(20)
            .background(DriverTheme.background.ignoresSafeArea())
            .navigationTitle("My Status")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(DriverTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
            .fullScreenCover(isPresented: $showCameraStudio) {
                DriverCameraStudioSheet(title: "Status Camera (0.5x–3x)", mode: .photoAndVideo) { media in
                    self.capturedMedia = media
                }
            }
        }
    }
}

// MARK: - 24h Status Viewer Sheet (Hold-to-Pause + Real Caption Only — Zero Fake Duty Fallback)
struct DriverStatusViewerSheet: View {
    let story: [String: Any]
    var onMessagePeer: (() -> Void)? = nil
    var onViewProfile: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var progress: Double = 0.0
    @State private var isPaused = false
    @State private var storyPlayer: AVPlayer?

    private var rawMediaUrl: String {
        story.string("media_url", fallback: story.string("file_url", fallback: story.string("url", fallback: story.string("image_url"))))
    }

    private var isVideoStory: Bool {
        let t = story.string("type").lowercased()
        let u = rawMediaUrl.lowercased()
        return t == "video" || u.hasSuffix(".mp4") || u.hasSuffix(".mov") || u.hasSuffix(".m4v")
    }

    var body: some View {
        let resolvedUrl = DriverMediaURL.resolve(rawMediaUrl)
        let captionText = story.string("caption", fallback: story.string("text")).trimmingCharacters(in: .whitespacesAndNewlines)

        ZStack {
            if resolvedUrl != nil {
                Color.black.ignoresSafeArea()
            } else {
                DriverTheme.surface.ignoresSafeArea()
            }

            if let mediaUrl = resolvedUrl {
                if isVideoStory {
                    VideoPlayer(player: storyPlayer)
                        .ignoresSafeArea()
                        .onAppear {
                            storyPlayer?.pause()
                            let player = AVPlayer(url: mediaUrl)
                            storyPlayer = player
                            player.play()
                        }
                } else {
                    AsyncImage(url: mediaUrl) { phase in
                        if case .success(let image) = phase {
                            image
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            ProgressView().tint(.white)
                        }
                    }
                }
            }

            VStack(spacing: 20) {
                ProgressView(value: progress, total: 1.0)
                    .tint(.white)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)

                HStack {
                    Text(story.string("user_name", fallback: "Team Status"))
                        .font(.headline.bold())
                        .foregroundStyle(.white)
                    Spacer()
                    if isPaused {
                        Text("PAUSED")
                            .font(.caption2.bold())
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    Button {
                        storyPlayer?.pause()
                        storyPlayer = nil
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.white)
                    }
                }
                .padding(.horizontal, 16)

                Spacer()
                if resolvedUrl == nil {
                    if !captionText.isEmpty {
                        Text(captionText)
                            .font(.title2.bold())
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .padding(24)
                    }
                    Spacer()
                } else if !captionText.isEmpty {
                    Text(captionText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.55))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .padding(.horizontal, 16)
                }

                HStack(spacing: 12) {
                    Button {
                        storyPlayer?.pause()
                        storyPlayer = nil
                        dismiss()
                        onMessagePeer?()
                    } label: {
                        Text("💬 Message")
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Capsule())
                    }
                    Button {
                        storyPlayer?.pause()
                        storyPlayer = nil
                        dismiss()
                        onViewProfile?()
                    } label: {
                        Text("⚡ View Profile")
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Capsule())
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    isPaused = true
                    storyPlayer?.pause()
                }
                .onEnded { _ in
                    isPaused = false
                    storyPlayer?.play()
                }
        )
        .onDisappear {
            storyPlayer?.pause()
            storyPlayer = nil
        }
        .task {
            while progress < 1.0 && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                if !isPaused {
                    progress = min(1.0, progress + 0.02)
                }
            }
            if progress >= 1.0 {
                storyPlayer?.pause()
                storyPlayer = nil
                dismiss()
            }
        }
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Universal `1x–5x` Zoomable Media Lightbox (Images + VideoPlayer + `PHPhotoLibrary` Save)
struct DriverMediaLightboxSheet: View {
    let item: DriverLightboxItem
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1.0
    @State private var videoPlayer: AVPlayer?
    @State private var isSavingToPhotos = false
    @State private var saveToastMessage: String?

    private var isVideoItem: Bool {
        let lower = item.url.lowercased()
        return lower.hasSuffix(".mp4") || lower.hasSuffix(".mov") || lower.hasSuffix(".m4v") || lower.hasSuffix(".m3u8")
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let url = DriverMediaURL.resolve(item.url) {
                if isVideoItem {
                    VideoPlayer(player: videoPlayer)
                        .ignoresSafeArea()
                        .onAppear {
                            videoPlayer?.pause()
                            let av = AVPlayer(url: url)
                            videoPlayer = av
                            av.play()
                        }
                        .onDisappear {
                            videoPlayer?.pause()
                            videoPlayer = nil
                        }
                } else {
                    AsyncImage(url: url) { phase in
                        if case .success(let image) = phase {
                            image
                                .resizable()
                                .scaledToFit()
                                .scaleEffect(scale)
                                .gesture(
                                    MagnificationGesture()
                                        .onChanged { val in scale = min(max(val, 1.0), 5.0) }
                                )
                                .onTapGesture(count: 2) {
                                    withAnimation(.spring()) {
                                        scale = scale > 1.1 ? 1.0 : 2.75
                                    }
                                }
                        } else {
                            ProgressView().tint(.white)
                        }
                    }
                }
            }
            VStack {
                HStack(spacing: 12) {
                    Text(item.title)
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer()

                    Button {
                        Task { await saveMediaToPhotoLibrary() }
                    } label: {
                        if isSavingToPhotos {
                            ProgressView().tint(.white).frame(width: 30, height: 30)
                        } else {
                            Label("Save", systemImage: "arrow.down.to.line")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.white.opacity(0.18))
                                .clipShape(Capsule())
                        }
                    }
                    .disabled(isSavingToPhotos)

                    if let shareUrl = DriverMediaURL.resolve(item.url) {
                        ShareLink(item: shareUrl) {
                            Image(systemName: "square.and.arrow.up")
                                .foregroundStyle(.white)
                                .padding(8)
                        }
                    }
                    Button {
                        videoPlayer?.pause()
                        videoPlayer = nil
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.white)
                    }
                }
                .padding(16)

                if let toast = saveToastMessage {
                    Text(toast)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(DriverTheme.emerald)
                        .clipShape(Capsule())
                }

                Spacer()
            }
        }
    }

    private func saveMediaToPhotoLibrary() async {
        guard let url = DriverMediaURL.resolve(item.url) else { return }
        isSavingToPhotos = true
        defer { isSavingToPhotos = false }

        let authStatus = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard authStatus == .authorized || authStatus == .limited else {
            saveToastMessage = "Enable Photos access in Settings to save media."
            return
        }

        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard !data.isEmpty else { return }

            if isVideoItem {
                let tmpUrl = FileManager.default.temporaryDirectory
                    .appendingPathComponent("driver_save_\(Int(Date().timeIntervalSince1970)).mp4")
                try data.write(to: tmpUrl, options: .atomic)
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: tmpUrl)
                }
                try? FileManager.default.removeItem(at: tmpUrl)
            } else {
                try await PHPhotoLibrary.shared().performChanges {
                    let req = PHAssetCreationRequest.forAsset()
                    req.addResource(with: .photo, data: data, options: nil)
                }
            }
            saveToastMessage = "Saved to Photos ✓"
        } catch {
            saveToastMessage = "Could not save media to Photos."
        }
    }
}

// MARK: - Forward Message Picker Sheet (Driver)
struct DriverForwardMessagePickerSheet: View {
    let messageText: String
    let onComplete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var conversations: [DriverConversation] = []

    var body: some View {
        NavigationStack {
            List(conversations) { conv in
                Button {
                    Task {
                        let body = "↪️ Forwarded:\n\(messageText)"
                        let payload: [String: Any] = ["message": body, "body": body, "type": "text"]
                        var sent = false
                        if conv.conversationId > 0 {
                            if (try? await DriverAPIClient.shared.post("v1/chat/conversations/\(conv.conversationId)/messages", body: payload)) != nil {
                                sent = true
                            }
                        }
                        if !sent && !conv.uuid.isEmpty {
                            _ = try? await DriverAPIClient.shared.post("messenger/conversations/\(conv.uuid)/messages", body: payload)
                        }
                        await MainActor.run {
                            onComplete()
                            dismiss()
                        }
                    }
                } label: {
                    HStack {
                        DriverAvatarView(url: conv.avatar, name: conv.title, size: 38)
                        Text(conv.title)
                            .font(.subheadline.bold())
                            .foregroundStyle(DriverTheme.ink)
                        Spacer()
                        Image(systemName: "paperplane.fill").foregroundStyle(DriverTheme.teal)
                    }
                }
                .listRowBackground(DriverTheme.surface)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(DriverTheme.background.ignoresSafeArea())
            .navigationTitle("Forward Message To...")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(DriverTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                if let res = try? await DriverAPIClient.shared.get("v1/chat/conversations") {
                    let list = res.dictArray("data").isEmpty ? res.dictArray("conversations") : res.dictArray("data")
                    conversations = list.map { DriverConversation.parse($0) }.filter { $0.isAllowedForDriverViewer }
                }
                if conversations.isEmpty, let res = try? await DriverAPIClient.shared.get("messenger/inbox") {
                    let list = res.dictArray("conversations").isEmpty ? res.dictArray("data") : res.dictArray("conversations")
                    conversations = list.map { DriverConversation.parse($0) }.filter { $0.isAllowedForDriverViewer }
                }
            }
        }
    }
}

// MARK: - Unified Social & Contact Profile Sheet (Driver)
struct DriverContactProfileSheet: View {
    let userId: Int
    let fallbackName: String
    let fallbackAvatar: String
    @Environment(\.dismiss) private var dismiss
    @State private var isFollowing = false
    @State private var followersCount = 0
    @State private var followingCount = 0
    @State private var likesCount = 0
    @State private var reelsCount = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                DriverAvatarView(url: fallbackAvatar, name: fallbackName, size: 84)
                Text(fallbackName)
                    .font(.headline.bold())
                    .foregroundStyle(DriverTheme.ink)
                let handle = fallbackName.lowercased().replacingOccurrences(of: " ", with: "")
                Text("🔗 lipslay.ae/\(handle)")
                    .font(.caption.bold())
                    .foregroundStyle(DriverTheme.teal)

                HStack(spacing: 0) {
                    statBox(val: "\(reelsCount)", label: "Posts & Reels")
                    statBox(val: "\(followersCount)", label: "Followers")
                    statBox(val: "\(followingCount)", label: "Following")
                    statBox(val: "\(likesCount)", label: "Likes")
                }
                .padding(.vertical, 10)
                .background(DriverTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 12))

                if userId > 0 && userId != DriverSessionStore.shared.userId {
                    Button {
                        isFollowing.toggle()
                        Task {
                            _ = try? await DriverAPIClient.shared.post("v1/users/\(userId)/follow")
                        }
                    } label: {
                        Text(isFollowing ? "✓ Following" : "+ Follow")
                            .font(.subheadline.bold())
                            .foregroundStyle(isFollowing ? DriverTheme.ink : .white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(isFollowing ? DriverTheme.surfaceElevated : DriverTheme.teal)
                            .clipShape(Capsule())
                    }
                }
                Spacer()
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DriverTheme.background.ignoresSafeArea())
            .navigationTitle("Contact Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(DriverTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                if userId > 0, let res = try? await DriverAPIClient.shared.get("v1/social-profile/\(userId)") {
                    let d = res.dict("data") ?? res
                    isFollowing = d.bool("is_following")
                    followersCount = d.int("followers_count")
                    followingCount = d.int("following_count")
                    likesCount = d.int("likes_count")
                    reelsCount = d.dictArray("reels").count
                }
            }
        }
    }

    private func statBox(val: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(val)
                .font(.subheadline.bold())
                .foregroundStyle(DriverTheme.ink)
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(DriverTheme.textMuted)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - PIN-Locked Chat Vault Sheet
struct DriverChatVaultPinSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onUnlocked: () -> Void

    @State private var enteredPin: String = ""
    @State private var confirmPin: String = ""
    @State private var errorMessage: String?
    @State private var hasExistingPin: Bool = DriverKeychain.hasVaultPin()

    private var isCreatingNewPin: Bool {
        !hasExistingPin
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                ZStack {
                    Circle()
                        .fill(DriverPalette.amber.opacity(0.18))
                        .frame(width: 68, height: 68)
                    Image(systemName: isCreatingNewPin ? "lock.badge.plus.fill" : "lock.shield.fill")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(DriverPalette.amber)
                }

                Text(isCreatingNewPin ? "Create 4-Digit Vault PIN" : "Unlock Chat Vault")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(DriverTheme.ink)

                Text(isCreatingNewPin
                     ? "Set a 4-digit PIN to protect locked conversations hidden from your main inbox."
                     : "Enter your 4-digit Chat Vault PIN to view locked conversations.")
                    .font(.caption)
                    .foregroundStyle(DriverTheme.textMuted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                SecureField("4-Digit PIN", text: $enteredPin)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.center)
                    .font(.title2.weight(.bold))
                    .padding(14)
                    .background(DriverTheme.surface)
                    .foregroundStyle(DriverTheme.ink)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .onChange(of: enteredPin) { _, val in
                        let digits = val.filter(\.isNumber)
                        if digits.count > 4 { enteredPin = String(digits.prefix(4)) }
                        else if digits != val { enteredPin = digits }
                    }

                if isCreatingNewPin {
                    SecureField("Confirm 4-Digit PIN", text: $confirmPin)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.center)
                        .font(.title2.weight(.bold))
                        .padding(14)
                        .background(DriverTheme.surface)
                        .foregroundStyle(DriverTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .onChange(of: confirmPin) { _, val in
                            let digits = val.filter(\.isNumber)
                            if digits.count > 4 { confirmPin = String(digits.prefix(4)) }
                            else if digits != val { confirmPin = digits }
                        }
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(DriverPalette.danger)
                }

                Button {
                    submitPin()
                } label: {
                    Text(isCreatingNewPin ? "Save PIN & Unlock Vault" : "Unlock Vault")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(enteredPin.count == 4 ? .white : DriverTheme.ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(enteredPin.count == 4 ? DriverTheme.teal : DriverTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .disabled(enteredPin.count != 4)

                Spacer()
            }
            .padding(22)
            .background(DriverTheme.background.ignoresSafeArea())
            .navigationTitle("Chat Vault")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(DriverTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func submitPin() {
        errorMessage = nil
        if isCreatingNewPin {
            guard enteredPin.count == 4 else {
                errorMessage = "Please enter a 4-digit PIN."
                return
            }
            guard enteredPin == confirmPin else {
                errorMessage = "PINs do not match."
                return
            }
            DriverKeychain.saveVaultPin(enteredPin)
            hasExistingPin = true
            dismiss()
            onUnlocked()
        } else if DriverKeychain.verifyVaultPin(enteredPin) {
            dismiss()
            onUnlocked()
        } else {
            errorMessage = "Incorrect PIN. Please try again."
            enteredPin = ""
        }
    }
}

// MARK: - Schedule Message Sheet
struct DriverScheduleMessageSheet: View {
    @Environment(\.dismiss) private var dismiss
    let initialMessage: String
    let onSchedule: (String, Date) -> Void

    @State private var messageText: String = ""
    @State private var scheduledDate: Date = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date()

    var body: some View {
        NavigationStack {
            Form {
                Section("Message") {
                    TextField("Type message to schedule...", text: $messageText, axis: .vertical)
                        .lineLimit(3...6)
                }
                Section("Delivery Time") {
                    DatePicker(
                        "Send At",
                        selection: $scheduledDate,
                        in: Date()...,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                }
                Section {
                    Button {
                        let clean = messageText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty else { return }
                        dismiss()
                        onSchedule(clean, scheduledDate)
                    } label: {
                        HStack {
                            Spacer()
                            let isSchedDisabled = messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            Label("Schedule Message", systemImage: "clock.badge.checkmark.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(isSchedDisabled ? DriverTheme.ink : .white)
                            Spacer()
                        }
                        .padding(.vertical, 6)
                        .background(messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? DriverTheme.surfaceElevated : DriverTheme.teal)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .disabled(messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .listRowBackground(Color.clear)
                }
            }
            .scrollContentBackground(.hidden)
            .background(DriverTheme.background.ignoresSafeArea())
            .navigationTitle("Schedule Message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(DriverTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                messageText = initialMessage
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Call Info Detail Sheet
struct DriverCallDetailItem: Identifiable {
    let id = UUID()
    let raw: [String: Any]
}

struct DriverCallInfoDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let call: [String: Any]
    let onCallBack: (Bool, Int, String) -> Void

    var body: some View {
        let myId = DriverSessionStore.shared.userId
        let rawName = call.string("peer_name", fallback: call.string("callee_name", fallback: call.string("caller_name", fallback: call.string("title", fallback: "Dispatch Call"))))
        let displayName = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "google" ? "Dispatch Call" : rawName
        let isVideo = call.string("type").lowercased() == "video"
        let peerId = call.int("caller_id") == myId ? call.int("callee_id") : call.int("caller_id")
        let direction = call.int("caller_id") == myId ? "Outgoing" : "Incoming"
        let status = call.string("status", fallback: "Completed").capitalized
        let durationSecs = call.int("duration_seconds", fallback: call.int("duration"))
        let durationLabel = durationSecs > 0
            ? String(format: "%02d:%02d", durationSecs / 60, durationSecs % 60)
            : call.string("duration_formatted", fallback: "—")
        let timestamp = call.string("created_at_human", fallback: call.string("created_at", fallback: "Recent"))
        let orderId = call.int("order_id", fallback: call.int("booking_id"))

        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        DriverAvatarView(url: call.string("peer_avatar", fallback: call.string("avatar")), name: displayName, size: 54)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(displayName)
                                .font(.headline.weight(.bold))
                                .foregroundStyle(DriverTheme.ink)
                            Text("\(direction) \(isVideo ? "Video" : "Voice") Call")
                                .font(.caption)
                                .foregroundStyle(DriverTheme.teal)
                        }
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(DriverTheme.surface)
                }

                Section("Call Details") {
                    LabeledContent("Status", value: status)
                        .listRowBackground(DriverTheme.surface)
                    LabeledContent("Duration", value: durationLabel)
                        .listRowBackground(DriverTheme.surface)
                    LabeledContent("Time", value: timestamp)
                        .listRowBackground(DriverTheme.surface)
                    if orderId > 0 {
                        LabeledContent("Dispatch Trip", value: "#\(orderId)")
                            .listRowBackground(DriverTheme.surface)
                    }
                }

                if peerId > 0 {
                    Section {
                        Button {
                            dismiss()
                            onCallBack(false, peerId, displayName)
                        } label: {
                            Label("Voice Call Back", systemImage: "phone.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(DriverTheme.emerald)
                        }
                        .listRowBackground(DriverTheme.surface)

                        Button {
                            dismiss()
                            onCallBack(true, peerId, displayName)
                        } label: {
                            Label("Video Call Back", systemImage: "video.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(DriverTheme.teal)
                        }
                        .listRowBackground(DriverTheme.surface)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(DriverTheme.background.ignoresSafeArea())
            .navigationTitle("Call Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(DriverTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Persistent Local Scheduled Outbox & Auto-Dispatcher (`core-chat` Parity)

struct DriverScheduledOutboxItem: Identifiable, Codable, Hashable {
    let id: String
    let conversationId: Int
    let conversationUuid: String
    let peerTitle: String
    let isBroadcast: Bool
    let message: String
    let scheduledAt: Date
    let createdAt: Date
    var status: String // "pending" | "sending" | "failed"
    var lastError: String?
}

@MainActor
final class DriverScheduledOutboxStore: ObservableObject {
    static let shared = DriverScheduledOutboxStore()
    private static let storageKey = "driver_scheduled_outbox_v1"

    @Published private(set) var items: [DriverScheduledOutboxItem] = []
    private var dispatcherTask: Task<Void, Never>?

    private init() {
        loadPersisted()
    }

    func items(forConversationId convId: Int, uuid: String) -> [DriverScheduledOutboxItem] {
        items.filter { item in
            if !uuid.isEmpty && !item.conversationUuid.isEmpty {
                return item.conversationUuid == uuid
            }
            if convId > 0 && item.conversationId > 0 {
                return item.conversationId == convId
            }
            return false
        }
    }

    @discardableResult
    func enqueue(
        conversationId: Int,
        conversationUuid: String,
        peerTitle: String,
        isBroadcast: Bool,
        message: String,
        scheduledAt: Date
    ) -> DriverScheduledOutboxItem {
        let item = DriverScheduledOutboxItem(
            id: UUID().uuidString,
            conversationId: conversationId,
            conversationUuid: conversationUuid,
            peerTitle: peerTitle,
            isBroadcast: isBroadcast,
            message: message,
            scheduledAt: scheduledAt,
            createdAt: Date(),
            status: "pending",
            lastError: nil
        )
        items.append(item)
        items.sort { $0.scheduledAt < $1.scheduledAt }
        persist()
        return item
    }

    func cancel(id: String) {
        items.removeAll { $0.id == id }
        persist()
    }

    func retryNow(id: String) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].status = "pending"
        items[idx].lastError = nil
        persist()
        Task { await dispatchItem(id: id) }
    }

    func startAutoDispatcherIfNeeded() {
        guard dispatcherTask == nil || dispatcherTask?.isCancelled == true else { return }
        dispatcherTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                if DriverApiClient.isAppInForeground && DriverSessionStore.shared.isLoggedIn {
                    await self?.processDueItems()
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    func processDueItems() async {
        let now = Date()
        let dueIds = items
            .filter { $0.status == "pending" && $0.scheduledAt <= now }
            .map(\.id)
        for id in dueIds {
            await dispatchItem(id: id)
        }
    }

    private func dispatchItem(id: String) async {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        guard items[idx].status != "sending" else { return }
        let item = items[idx]
        items[idx].status = "sending"
        items[idx].lastError = nil
        persist()

        let iso = ISO8601DateFormatter().string(from: item.scheduledAt)
        let payload: [String: Any] = [
            "message": item.message,
            "body": item.message,
            "type": "text",
            "scheduled_at": iso,
            "is_scheduled": true
        ]

        var dispatched = false
        var lastErrorMsg: String?

        if item.isBroadcast && !item.conversationUuid.isEmpty {
            do {
                _ = try await DriverAPIClient.shared.post("messenger/broadcasts/\(item.conversationUuid)/send", body: payload)
                dispatched = true
            } catch {
                lastErrorMsg = error.localizedDescription
            }
        }
        if !dispatched && !item.conversationUuid.isEmpty {
            do {
                _ = try await DriverAPIClient.shared.post("messenger/conversations/\(item.conversationUuid)/messages", body: payload)
                dispatched = true
            } catch {
                lastErrorMsg = error.localizedDescription
            }
        }
        if !dispatched && item.conversationId > 0 {
            do {
                _ = try await DriverAPIClient.shared.post("v1/chat/conversations/\(item.conversationId)/messages", body: payload)
                dispatched = true
            } catch {
                lastErrorMsg = error.localizedDescription
            }
        }

        if dispatched {
            items.removeAll { $0.id == id }
            persist()
            NotificationCenter.default.post(
                name: .driverRealtimeChatEvent,
                object: nil,
                userInfo: [
                    "event": "ScheduledMessageDispatched",
                    "conversation_uuid": item.conversationUuid,
                    "conversation_id": item.conversationId
                ]
            )
        } else if let curIdx = items.firstIndex(where: { $0.id == id }) {
            items[curIdx].status = "failed"
            items[curIdx].lastError = lastErrorMsg ?? "Delivery failed. Tap Retry to send."
            persist()
        }
    }

    private func loadPersisted() {
        guard let data = UserDefaults.standard.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode([DriverScheduledOutboxItem].self, from: data) else {
            return
        }
        items = decoded.map { item in
            var copy = item
            if copy.status == "sending" { copy.status = "pending" }
            return copy
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

// MARK: - Thread `+` Attachment Sheet (Camera, Photos, Document, Location, Poll, Schedule, View-Once)

struct DriverThreadAttachmentSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var isViewOnceMode: Bool
    let scheduledCount: Int
    let onCamera: () -> Void
    let onPhotos: () -> Void
    let onDocument: () -> Void
    let onLocation: () -> Void
    let onPoll: () -> Void
    let onSchedule: () -> Void
    let onScheduledQueue: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                    attachmentTile(title: "Camera", icon: "camera.fill", tint: DriverTheme.teal) {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { onCamera() }
                    }
                    attachmentTile(title: "Photos & Video", icon: "photo.on.rectangle.angled", tint: .blue) {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { onPhotos() }
                    }
                    attachmentTile(title: "Document", icon: "doc.fill", tint: .indigo) {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { onDocument() }
                    }
                    attachmentTile(title: "Location", icon: "location.fill", tint: DriverTheme.emerald) {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { onLocation() }
                    }
                    attachmentTile(title: "Poll", icon: "chart.bar.doc.horizontal", tint: DriverTheme.gold) {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { onPoll() }
                    }
                    attachmentTile(title: "Schedule", icon: "clock.badge.checkmark", tint: DriverPalette.amber) {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { onSchedule() }
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        isViewOnceMode.toggle()
                        dismiss()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: isViewOnceMode ? "1.circle.fill" : "1.circle")
                                .foregroundStyle(DriverTheme.emerald)
                            Text(isViewOnceMode ? "View-Once: ON" : "View-Once Mode")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(DriverTheme.ink)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(DriverTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)

                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { onScheduledQueue() }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "tray.full.fill")
                                .foregroundStyle(DriverPalette.amber)
                            Text("Outbox (\(scheduledCount))")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(DriverTheme.ink)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(DriverTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 0)
            }
            .padding(18)
            .background(DriverTheme.background.ignoresSafeArea())
            .navigationTitle("Share & Tools")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .presentationDetents([.height(340), .medium])
    }

    private func attachmentTile(title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(tint.opacity(0.16))
                        .frame(width: 52, height: 52)
                    Image(systemName: icon)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(tint)
                }
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DriverTheme.ink)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(DriverTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(DriverTheme.border, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Create Poll Sheet (`core-chat` Cross-OS Poll Schema)

struct DriverCreatePollSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onCreate: (String, [String], Bool) -> Void

    @State private var question: String = ""
    @State private var options: [String] = ["", ""]
    @State private var allowMultiple: Bool = false

    private var cleanedQuestion: String {
        question.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var cleanedOptions: [String] {
        options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private var canSubmit: Bool {
        !cleanedQuestion.isEmpty && cleanedOptions.count >= 2 && cleanedOptions.count <= 6
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Poll Question") {
                    TextField("Ask a question...", text: $question, axis: .vertical)
                        .lineLimit(2...4)
                }

                Section("Options (2–6)") {
                    ForEach(options.indices, id: \.self) { idx in
                        HStack {
                            TextField(
                                "Option \(idx + 1)",
                                text: Binding(
                                    get: { idx < options.count ? options[idx] : "" },
                                    set: { newVal in
                                        if idx < options.count {
                                            options[idx] = newVal
                                        }
                                    }
                                )
                            )
                            if options.count > 2 {
                                Button(role: .destructive) {
                                    if options.count > 2, options.indices.contains(idx) {
                                        options.remove(at: idx)
                                    }
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(DriverPalette.danger)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if options.count < 6 {
                        Button {
                            options.append("")
                        } label: {
                            Label("Add Option", systemImage: "plus.circle.fill")
                                .foregroundStyle(DriverTheme.teal)
                        }
                    }
                }

                Section("Settings") {
                    Toggle("Allow Multiple Answers", isOn: $allowMultiple)
                }

                Section {
                    Button {
                        guard canSubmit else { return }
                        let q = cleanedQuestion
                        let opts = Array(cleanedOptions.prefix(6))
                        let multi = allowMultiple
                        dismiss()
                        onCreate(q, opts, multi)
                    } label: {
                        HStack {
                            Spacer()
                            Label("Send Poll", systemImage: "chart.bar.doc.horizontal.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(canSubmit ? .white : DriverTheme.ink)
                            Spacer()
                        }
                        .padding(.vertical, 8)
                        .background(canSubmit ? DriverTheme.teal : DriverTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .disabled(!canSubmit)
                    .listRowBackground(Color.clear)
                }
            }
            .scrollContentBackground(.hidden)
            .background(DriverTheme.background.ignoresSafeArea())
            .navigationTitle("Create Poll")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(DriverTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Scheduled Outbox Queue Viewer & Cancel Sheet

struct DriverScheduledOutboxSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = DriverScheduledOutboxStore.shared
    let conversationId: Int
    let conversationUuid: String
    @State private var showAllThreads: Bool = false

    private var displayedItems: [DriverScheduledOutboxItem] {
        if showAllThreads || (conversationId == 0 && conversationUuid.isEmpty) {
            return store.items
        }
        return store.items(forConversationId: conversationId, uuid: conversationUuid)
    }

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        return df
    }()

    var body: some View {
        NavigationStack {
            List {
                if conversationId > 0 || !conversationUuid.isEmpty {
                    Section {
                        Toggle("Show All Conversations (\(store.items.count))", isOn: $showAllThreads)
                    }
                }

                if displayedItems.isEmpty {
                    Section {
                        VStack(spacing: 10) {
                            Image(systemName: "clock.badge.checkmark")
                                .font(.largeTitle)
                                .foregroundStyle(DriverTheme.textMuted)
                            Text("No Scheduled Messages")
                                .font(.headline)
                            Text("Messages scheduled from the composer auto-send when due while the app is active.")
                                .font(.caption)
                                .foregroundStyle(DriverTheme.textMuted)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                    }
                } else {
                    Section("Queued Messages (\(displayedItems.count))") {
                        ForEach(displayedItems) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(item.peerTitle.isEmpty ? "Conversation" : item.peerTitle)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(DriverTheme.teal)
                                    Spacer()
                                    Text(item.status.uppercased())
                                        .font(.system(size: 10, weight: .heavy))
                                        .foregroundStyle(item.status == "failed" ? DriverPalette.danger : DriverPalette.amber)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background((item.status == "failed" ? DriverPalette.danger : DriverPalette.amber).opacity(0.14))
                                        .clipShape(Capsule())
                                }

                                Text(item.message)
                                    .font(.subheadline)
                                    .foregroundStyle(DriverTheme.ink)
                                    .lineLimit(3)

                                Text("Due: \(Self.dateFormatter.string(from: item.scheduledAt))")
                                    .font(.caption2)
                                    .foregroundStyle(DriverTheme.textMuted)

                                if let err = item.lastError, !err.isEmpty {
                                    Text(err)
                                        .font(.caption2)
                                        .foregroundStyle(DriverPalette.danger)
                                }

                                HStack(spacing: 12) {
                                    if item.status == "failed" {
                                        Button("Retry Now") {
                                            store.retryNow(id: item.id)
                                        }
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(DriverTheme.teal)
                                    }
                                    Spacer()
                                    Button("Cancel Send", role: .destructive) {
                                        store.cancel(id: item.id)
                                    }
                                    .font(.caption.weight(.bold))
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(DriverTheme.background.ignoresSafeArea())
            .navigationTitle("Scheduled Outbox")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
