import Foundation

public enum VelCallAPIError: LocalizedError {
    case invalidURL
    case notModified
    case unauthorized
    case httpError(Int, String)
    case planRequired(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid VelCall URL"
        case .notModified:
            return "Not Modified"
        case .unauthorized:
            return "Session expired. Please sign in again."
        case .httpError(let code, let msg):
            return msg.isEmpty ? "Request failed (HTTP \(code))" : msg
        case .planRequired(let msg):
            return msg
        }
    }
}

public final class VelCallAPI: @unchecked Sendable {
    public static let shared = VelCallAPI()
    public let baseURL = "https://velcall.com/api/"

    private let session: URLSession
    private let tokenLock = NSLock()
    private var _token: String?
    private let etagLock = NSLock()
    private var etagMap: [String: String] = [:]

    public var onUnauthorized: (@Sendable () -> Void)?

    public var token: String? {
        get {
            tokenLock.lock()
            defer { tokenLock.unlock() }
            return _token
        }
        set {
            tokenLock.lock()
            _token = newValue
            tokenLock.unlock()
        }
    }

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.httpMaximumConnectionsPerHost = 12
        cfg.urlCache = URLCache(
            memoryCapacity: 24 * 1024 * 1024,
            diskCapacity: 96 * 1024 * 1024,
            diskPath: "VelCallHTTP"
        )
        self.session = URLSession(configuration: cfg)
    }

    public func clearETags() {
        etagLock.lock()
        etagMap.removeAll()
        etagLock.unlock()
    }

    private func getETag(for key: String) -> String? {
        etagLock.lock()
        defer { etagLock.unlock() }
        return etagMap[key]
    }

    private func setETag(_ tag: String?, for key: String) {
        guard let tag, !tag.isEmpty else { return }
        etagLock.lock()
        etagMap[key] = tag
        etagLock.unlock()
    }

    private func send(
        _ method: String,
        path: String,
        body: [String: Any]? = nil,
        query: [String: String]? = nil,
        useETag: Bool = false
    ) async throws -> [String: Any] {
        let trimmedPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var comps = URLComponents(string: baseURL + trimmedPath)
        if let query, !query.isEmpty {
            comps?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = comps?.url else { throw VelCallAPIError.invalidURL }
        let etagKey = url.absoluteString

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("velcall", forHTTPHeaderField: "X-App-Brand")
        req.setValue("customer", forHTTPHeaderField: "X-Lipslay-App")
        req.setValue("ios", forHTTPHeaderField: "X-App-Platform")
        req.setValue("1", forHTTPHeaderField: "X-App-Foreground")

        let activeToken = token
        if let activeToken, !activeToken.isEmpty {
            req.setValue("Bearer \(activeToken)", forHTTPHeaderField: "Authorization")
        }
        if useETag, method == "GET", let cachedTag = getETag(for: etagKey) {
            req.setValue(cachedTag, forHTTPHeaderField: "If-None-Match")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, resp) = try await session.data(for: req)
        let http = resp as? HTTPURLResponse
        let code = http?.statusCode ?? 0

        if code == 304 {
            throw VelCallAPIError.notModified
        }
        if code == 401 {
            if let activeToken, !activeToken.isEmpty {
                onUnauthorized?()
            }
            throw VelCallAPIError.unauthorized
        }

        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        if code == 403, (json["code"] as? String) == "plan_required" {
            throw VelCallAPIError.planRequired((json["message"] as? String) ?? "Requires VelCall Plus (AED 9/mo)")
        }
        guard (200..<300).contains(code) else {
            let msg = (json["message"] as? String) ?? (json["error"] as? String) ?? ""
            throw VelCallAPIError.httpError(code, msg)
        }
        if useETag, method == "GET", let respTag = http?.value(forHTTPHeaderField: "ETag") {
            setETag(respTag, for: etagKey)
        }
        return json
    }

    private func sendMultipart(
        path: String,
        fields: [String: String],
        fileField: String,
        fileData: Data,
        fileName: String,
        mimeType: String
    ) async throws -> [String: Any] {
        let trimmedPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: baseURL + trimmedPath) else { throw VelCallAPIError.invalidURL }

        let boundary = "VelCallBoundary-\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 45
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("velcall", forHTTPHeaderField: "X-App-Brand")
        req.setValue("customer", forHTTPHeaderField: "X-Lipslay-App")
        req.setValue("ios", forHTTPHeaderField: "X-App-Platform")
        req.setValue("1", forHTTPHeaderField: "X-App-Foreground")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if let tok = token, !tok.isEmpty {
            req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        }

        var body = Data()
        for (k, v) in fields {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(k)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(v)\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"\(fileField)\"; filename=\"\(fileName)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        req.httpBody = body

        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 {
            if let tok = token, !tok.isEmpty { onUnauthorized?() }
            throw VelCallAPIError.unauthorized
        }
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard (200..<300).contains(code) else {
            let msg = (json["message"] as? String) ?? (json["error"] as? String) ?? ""
            throw VelCallAPIError.httpError(code, msg)
        }
        return json
    }

    // MARK: - Auth
    public func sendOtp(phone: String, name: String?) async throws {
        var payload: [String: Any] = ["phone": phone, "number": phone, "sim_matched": false, "prefer_sms": false]
        if let name, !name.trimmingCharacters(in: .whitespaces).isEmpty {
            payload["name"] = name.trimmingCharacters(in: .whitespaces)
        }
        _ = try await send("POST", path: "auth/phone/send-otp", body: payload)
    }

    public func verifyOtp(phone: String, code: String, name: String?) async throws -> (token: String, user: VCUser) {
        var payload: [String: Any] = ["phone": phone, "number": phone, "otp": code, "code": code]
        if let name, !name.trimmingCharacters(in: .whitespaces).isEmpty {
            payload["name"] = name.trimmingCharacters(in: .whitespaces)
        }
        let res = try await send("POST", path: "auth/phone/verify-otp", body: payload)
        let data = (res["data"] as? [String: Any]) ?? res
        let tok = ((data["token"] as? String) ?? (res["token"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tok.isEmpty else {
            throw NSError(domain: "VelCallAPI", code: 401, userInfo: [NSLocalizedDescriptionKey: "Verification failed: empty session token"])
        }
        let u = (data["user"] as? [String: Any]) ?? (res["user"] as? [String: Any]) ?? [:]
        let user = VCUser(
            id: intOf(u["id"]),
            name: strOf(u["name"], fallback: "VelCall User"),
            phone: u["phone"] as? String,
            avatar: u["avatar"] as? String,
            isOnline: true,
            about: strOf(u["about"] ?? u["bio"], fallback: "Available on VelCall")
        )
        return (tok, user)
    }

    public func logoutDevice() async {
        _ = try? await send("POST", path: "logout", body: ["device_type": "ios"])
    }

    // MARK: - Conversations & Messages
    public func listConversations(useETag: Bool = false) async throws -> [VCConversation] {
        let res: [String: Any]
        do {
            res = try await send("GET", path: "v1/plus/fast-inbox", useETag: useETag)
        } catch VelCallAPIError.notModified {
            throw VelCallAPIError.notModified
        } catch VelCallAPIError.unauthorized {
            throw VelCallAPIError.unauthorized
        } catch {
            res = try await send("GET", path: "v1/chat/conversations", useETag: useETag)
        }

        let raw = (res["conversations"] as? [[String: Any]])
            ?? ((res["data"] as? [String: Any])?["conversations"] as? [[String: Any]])
            ?? (res["data"] as? [[String: Any]])
            ?? []

        return raw.compactMap { item in
            let id = intOf(item["id"])
            guard id > 0 else { return nil }
            let peer = item["peer"] as? [String: Any]
            let typeStr = (item["type"] as? String)?.lowercased() ?? ""
            let isGroup = typeStr == "group" || boolOf(item["is_group"])
            let title = strOf(item["title"], fallback: strOf(peer?["name"], fallback: "Chat #\(id)"))
            let lastObj = item["last_message"] as? [String: Any]
            let preview = strOf(lastObj?["message"] ?? lastObj?["text"] ?? lastObj?["body"] ?? item["last_message"], fallback: "")
            let pinnedMsgId = intOf(item["pinned_message_id"])
            return VCConversation(
                id: id,
                uuid: strOf(item["uuid"], fallback: "conv-\(id)"),
                title: title,
                avatar: (item["avatar"] as? String) ?? (peer?["avatar"] as? String),
                isGroup: isGroup,
                peerId: peer.map { intOf($0["id"]) },
                peerPhone: peer?["phone"] as? String,
                isOnline: boolOf(peer?["is_online"] ?? item["is_online"]),
                isTyping: false,
                lastMessage: preview,
                lastMessageAt: strOf(item["last_message_at"] ?? item["updated_at"], fallback: ""),
                unreadCount: intOf(item["unread_count"]),
                isPinned: boolOf(item["is_pinned"]),
                isArchived: boolOf(item["is_archived"]),
                isMuted: boolOf(item["is_muted"]),
                isLocked: boolOf(item["is_locked"]),
                isFavourite: boolOf(item["is_favourite"]),
                disappearingSeconds: intOf(item["disappearing_seconds"]),
                pinnedMessageId: pinnedMsgId > 0 ? pinnedMsgId : nil
            )
        }
    }

    public func openDirect(peerId: Int) async throws -> Int {
        let res = try await send("POST", path: "v1/chat/conversations", body: ["peer_id": peerId, "type": "direct"])
        let conv = (res["conversation"] as? [String: Any]) ?? (res["data"] as? [String: Any]) ?? res
        let cid = intOf(conv["id"])
        guard cid > 0 else {
            throw NSError(domain: "VelCallAPI", code: 422, userInfo: [NSLocalizedDescriptionKey: "Could not open direct conversation"])
        }
        return cid
    }

    public func createGroup(title: String, memberIds: [Int]) async throws -> Int {
        let res = try await send("POST", path: "v1/chat/conversations", body: [
            "title": title,
            "type": "group",
            "member_ids": memberIds
        ])
        let conv = (res["conversation"] as? [String: Any]) ?? (res["data"] as? [String: Any]) ?? res
        let cid = intOf(conv["id"])
        guard cid > 0 else {
            throw NSError(domain: "VelCallAPI", code: 422, userInfo: [NSLocalizedDescriptionKey: "Could not create group conversation"])
        }
        return cid
    }

    public func listMessages(
        conversationId: Int,
        myUserId: Int,
        beforeId: Int? = nil,
        useETag: Bool = false
    ) async throws -> [VCMessage] {
        var query: [String: String] = ["per_page": "40"]
        if let beforeId, beforeId > 0 {
            query["before_id"] = "\(beforeId)"
        }
        let res: [String: Any]
        do {
            if beforeId == nil {
                res = try await send("GET", path: "v1/plus/fast-messages/\(conversationId)", query: query, useETag: useETag)
            } else {
                res = try await send("GET", path: "v1/chat/conversations/\(conversationId)/messages", query: query, useETag: false)
            }
        } catch VelCallAPIError.notModified {
            throw VelCallAPIError.notModified
        } catch VelCallAPIError.unauthorized {
            throw VelCallAPIError.unauthorized
        } catch {
            res = try await send("GET", path: "v1/chat/conversations/\(conversationId)/messages", query: query, useETag: useETag)
        }

        let raw = (res["messages"] as? [[String: Any]])
            ?? ((res["data"] as? [String: Any])?["data"] as? [[String: Any]])
            ?? (res["data"] as? [[String: Any]])
            ?? []

        return raw.compactMap { parseMessage($0, conversationId: conversationId, myUserId: myUserId) }
            .sorted { $0.id < $1.id }
    }

    private func parseMessage(_ m: [String: Any], conversationId: Int, myUserId: Int) -> VCMessage? {
        let id = intOf(m["id"])
        guard id > 0 else { return nil }
        let senderObj = m["sender"] as? [String: Any]
        let senderId = intOf(m["sender_id"] ?? m["user_id"] ?? senderObj?["id"])
        let senderName = strOf(m["sender_name"] ?? senderObj?["name"], fallback: senderId == myUserId ? "You" : "Member")
        let rawKind = strOf(m["kind"] ?? m["type"] ?? m["message_type"], fallback: "text").lowercased()
        let attachment = m["attachment_url"] as? String
        let mediaArr = (m["media_urls"] as? [String]) ?? (attachment.map { [$0] } ?? [])

        let kind: VCMessageKind
        switch rawKind {
        case "image", "photo": kind = .image
        case "video": kind = .video
        case "voice", "audio", "voice_note": kind = .voice
        case "video_note", "videonote": kind = .videoNote
        case "document", "file": kind = .document
        case "poll": kind = .poll
        case "event": kind = .event
        case "location": kind = .location
        case "contact", "contact_card": kind = .contact
        case "view_once", "viewonce": kind = .viewOnce
        case "sticker", "gif": kind = .sticker
        case "call", "call_log": kind = .callLog
        default:
            if let att = attachment?.lowercased() {
                if att.hasSuffix(".m4a") || att.hasSuffix(".aac") || att.hasSuffix(".ogg") {
                    kind = .voice
                } else if att.hasSuffix(".mp4") || att.hasSuffix(".mov") {
                    kind = .video
                } else if att.hasSuffix(".jpg") || att.hasSuffix(".jpeg") || att.hasSuffix(".png") || att.hasSuffix(".webp") {
                    kind = .image
                } else {
                    kind = .document
                }
            } else {
                kind = .text
            }
        }

        var reactions: [VCReactionItem] = []
        if let rArr = m["reactions"] as? [[String: Any]] {
            reactions = rArr.compactMap { r in
                let em = strOf(r["emoji"] ?? r["reaction"], fallback: "")
                guard !em.isEmpty else { return nil }
                return VCReactionItem(
                    emoji: em,
                    count: max(1, intOf(r["count"])),
                    reactedByMe: boolOf(r["reacted_by_me"] ?? r["mine"])
                )
            }
        } else if let rMap = m["reactions"] as? [String: Int] {
            reactions = rMap.map { VCReactionItem(emoji: $0.key, count: $0.value, reactedByMe: false) }
        }

        var pollPayload: VCPollPayload? = nil
        if let pObj = (m["poll"] as? [String: Any]) ?? ((m["meta"] as? [String: Any])?["poll"] as? [String: Any]) {
            let opts = ((pObj["options"] as? [[String: Any]]) ?? []).enumerated().map { idx, o in
                VCPollOption(
                    id: intOf(o["id"]) > 0 ? intOf(o["id"]) : idx + 1,
                    text: strOf(o["text"], fallback: "Option \(idx + 1)"),
                    votes: intOf(o["votes"]),
                    isSelected: boolOf(o["is_selected"] ?? o["voted"])
                )
            }
            pollPayload = VCPollPayload(
                question: strOf(pObj["question"], fallback: strOf(m["message"], fallback: "Poll")),
                options: opts,
                allowMultiple: boolOf(pObj["allow_multiple"])
            )
        }

        var eventPayload: VCEventPayload? = nil
        if let eObj = (m["event"] as? [String: Any]) ?? ((m["meta"] as? [String: Any])?["event"] as? [String: Any]) {
            eventPayload = VCEventPayload(
                title: strOf(eObj["title"], fallback: "Event"),
                startsAt: strOf(eObj["starts_at"], fallback: "Upcoming"),
                location: strOf(eObj["location"], fallback: "VelCall Room"),
                isGoing: boolOf(eObj["is_going"]),
                goingCount: max(1, intOf(eObj["going_count"]))
            )
        }

        var locPayload: VCLocationPayload? = nil
        if let lObj = (m["location"] as? [String: Any]) ?? ((m["meta"] as? [String: Any])?["location"] as? [String: Any]),
           let lat = (lObj["latitude"] as? Double) ?? Double("\(lObj["latitude"] ?? "")"),
           let lon = (lObj["longitude"] as? Double) ?? Double("\(lObj["longitude"] ?? "")"),
           lat.isFinite, lon.isFinite {
            locPayload = VCLocationPayload(
                latitude: lat,
                longitude: lon,
                label: strOf(lObj["label"] ?? lObj["address"], fallback: "Shared Location")
            )
        }

        var contactPayload: VCContactPayload? = nil
        if let cObj = (m["contact_card"] as? [String: Any]) ?? ((m["meta"] as? [String: Any])?["contact"] as? [String: Any]) {
            contactPayload = VCContactPayload(
                name: strOf(cObj["name"], fallback: "Contact"),
                phone: strOf(cObj["phone"], fallback: ""),
                userId: intOf(cObj["user_id"]) > 0 ? intOf(cObj["user_id"]) : nil
            )
        }

        let rawWave = (m["waveform"] as? [Double]) ?? []
        let waveform = rawWave.filter { $0.isFinite }.map { Float($0) }
        let replyObj = m["reply_to"] as? [String: Any]
        let replyId = intOf(m["reply_to_id"] ?? replyObj?["id"])
        let deleted = boolOf(m["deleted_for_everyone"] ?? m["is_deleted"])

        return VCMessage(
            id: id,
            clientUuid: strOf(m["client_uuid"], fallback: "msg-\(id)"),
            conversationId: conversationId,
            senderId: senderId,
            senderName: senderName,
            isMine: senderId == myUserId,
            kind: kind,
            text: deleted ? "This message was deleted" : strOf(m["message"] ?? m["body"] ?? m["text"], fallback: ""),
            attachmentUrl: attachment,
            mediaUrls: mediaArr,
            createdAt: strOf(m["created_at"], fallback: ""),
            isRead: m["read_at"] != nil && !(m["read_at"] is NSNull),
            isDelivered: true,
            isFailed: false,
            isStarred: boolOf(m["is_starred"]),
            isPinned: boolOf(m["is_pinned"]),
            isEdited: boolOf(m["is_edited"]),
            isDeletedForEveryone: deleted,
            isViewOnce: kind == .viewOnce || boolOf(m["view_once"]),
            isViewOnceOpened: boolOf(m["view_once_opened"]),
            scheduledAt: m["scheduled_at"] as? String,
            replyToId: replyId > 0 ? replyId : nil,
            replyToSender: replyObj.map { strOf($0["sender_name"], fallback: "Reply") },
            replyToPreview: replyObj.map { strOf($0["message"] ?? $0["text"], fallback: "") },
            voiceDurationSec: intOf(m["voice_duration"] ?? m["duration_sec"]),
            waveform: waveform,
            reactions: reactions,
            poll: pollPayload,
            event: eventPayload,
            location: locPayload,
            contactCard: contactPayload,
            fileName: m["file_name"] as? String,
            fileSizeBytes: intOf(m["file_size"])
        )
    }

    public func sendText(
        conversationId: Int,
        text: String,
        replyToId: Int? = nil,
        clientUuid: String? = nil,
        scheduledAt: String? = nil
    ) async throws {
        var body: [String: Any] = ["message": text]
        if let replyToId, replyToId > 0 { body["reply_to_id"] = replyToId }
        if let clientUuid, !clientUuid.isEmpty { body["client_uuid"] = clientUuid }
        if let scheduledAt, !scheduledAt.isEmpty {
            _ = try await send("POST", path: "v1/plus/scheduled", body: [
                "conversation_id": conversationId,
                "message": text,
                "scheduled_at": scheduledAt
            ])
            return
        }
        _ = try await send("POST", path: "v1/chat/conversations/\(conversationId)/messages", body: body)
    }

    public func editMessage(messageId: Int, text: String) async throws {
        _ = try await send("PUT", path: "v1/chat/messages/\(messageId)", body: ["message": text])
    }

    public func deleteMessage(messageId: Int, scope: String = "everyone") async throws {
        do {
            _ = try await send("DELETE", path: "v1/plus/messages/\(messageId)", query: ["scope": scope])
        } catch {
            _ = try await send("DELETE", path: "v1/chat/messages/\(messageId)")
        }
    }

    public func react(messageId: Int, emoji: String) async throws {
        _ = try await send("POST", path: "v1/chat/messages/\(messageId)/reaction", body: ["reaction": emoji])
    }

    public func starMessage(messageId: Int, starred: Bool) async throws {
        _ = try await send("POST", path: "v1/chat/messages/\(messageId)/star", body: ["starred": starred])
    }

    public func listStarred(myUserId: Int) async throws -> [VCMessage] {
        let res = try await send("GET", path: "messenger/starred")
        let raw = (res["messages"] as? [[String: Any]]) ?? (res["data"] as? [[String: Any]]) ?? []
        return raw.compactMap { m in
            let cid = intOf(m["conversation_id"])
            return parseMessage(m, conversationId: cid, myUserId: myUserId)
        }
    }

    public func pinConversation(conversationId: Int, pinned: Bool) async throws {
        _ = try await send("POST", path: "v1/chat/conversations/\(conversationId)/pin", body: ["pinned": pinned])
    }

    public func pinMessage(conversationId: Int, messageId: Int?) async throws {
        var body: [String: Any] = [:]
        if let messageId { body["message_id"] = messageId } else { body["unpin"] = true }
        _ = try await send("POST", path: "v1/chat/conversations/\(conversationId)/pin-message", body: body)
    }

    public func sendTyping(conversationId: Int, isRecording: Bool = false) async {
        _ = try? await send("POST", path: "v1/chat/conversations/\(conversationId)/typing", body: [
            "typing": true,
            "recording": isRecording
        ])
    }

    public func fastRead(conversationId: Int, suppress: Bool = false) async {
        _ = try? await send("POST", path: "v1/plus/fast-read/\(conversationId)", body: ["suppress_read_receipt": suppress])
    }

    public func uploadMedia(
        conversationId: Int,
        fileData: Data,
        fileName: String,
        mimeType: String,
        kind: String,
        durationSec: Int = 0,
        waveform: [Float] = [],
        isViewOnce: Bool = false,
        caption: String = ""
    ) async throws {
        let safeWave = waveform.filter { $0.isFinite }.map { Double($0) }
        let waveJSON: String
        if let d = try? JSONSerialization.data(withJSONObject: safeWave),
           let s = String(data: d, encoding: .utf8) {
            waveJSON = s
        } else {
            waveJSON = "[]"
        }
        var fields: [String: String] = [
            "conversation_id": "\(conversationId)",
            "kind": kind,
            "duration_sec": "\(durationSec)",
            "waveform": waveJSON,
            "view_once": isViewOnce ? "1" : "0"
        ]
        if !caption.isEmpty { fields["message"] = caption }
        _ = try await sendMultipart(
            path: "v1/chat/media/upload",
            fields: fields,
            fileField: "file",
            fileData: fileData,
            fileName: fileName,
            mimeType: mimeType
        )
    }

    public func sendRichMessage(conversationId: Int, kind: String, payload: [String: Any]) async throws {
        var body = payload
        body["kind"] = kind
        _ = try await send("POST", path: "v1/plus/conversations/\(conversationId)/rich-message", body: body)
    }

    public func votePoll(conversationId: Int, messageId: Int, optionId: Int) async throws {
        _ = try await send("POST", path: "v1/plus/conversations/\(conversationId)/rich-message", body: [
            "kind": "poll_vote",
            "message_id": messageId,
            "option_id": optionId
        ])
    }

    public func fetchLinkPreview(url: String) async -> (title: String, host: String)? {
        guard let res = try? await send("GET", path: "v1/plus/link-preview", query: ["url": url]) else { return nil }
        let data = (res["data"] as? [String: Any]) ?? res
        let title = strOf(data["title"], fallback: "")
        guard !title.isEmpty else { return nil }
        let host = URL(string: url)?.host ?? "velcall.com"
        return (title, host)
    }

    // MARK: - Turbo Status 2.0
    public func fetchStatusFeed(myUserId: Int) async throws -> [VCStatusRing] {
        let res = try await send("GET", path: "messenger/status-feed")
        let raw = (res["rings"] as? [[String: Any]])
            ?? (res["statuses"] as? [[String: Any]])
            ?? (res["data"] as? [[String: Any]])
            ?? []

        return raw.compactMap { r in
            let uid = intOf(r["user_id"] ?? r["id"])
            guard uid > 0 else { return nil }
            let uName = strOf(r["user_name"] ?? r["name"], fallback: uid == myUserId ? "My Status" : "VelCall User")
            let uAvatar = r["avatar"] as? String
            let slidesRaw = (r["slides"] as? [[String: Any]]) ?? (r["items"] as? [[String: Any]]) ?? [r]
            let slides: [VCStatusSlide] = slidesRaw.compactMap { s in
                let sid = strOf(s["id"] ?? s["uuid"], fallback: "")
                guard !sid.isEmpty else { return nil }
                return VCStatusSlide(
                    id: sid,
                    userId: uid,
                    userName: uName,
                    userAvatar: uAvatar,
                    kind: strOf(s["kind"] ?? s["type"], fallback: "text"),
                    text: strOf(s["text"] ?? s["caption"], fallback: ""),
                    mediaUrl: s["media_url"] as? String,
                    caption: strOf(s["caption"], fallback: ""),
                    bgHex: strOf(s["bg_hex"] ?? s["background_color"], fallback: "#141720"),
                    fontIndex: intOf(s["font_index"]),
                    createdAt: strOf(s["created_at"], fallback: "Just now"),
                    viewCount: intOf(s["view_count"] ?? s["views_count"]),
                    isViewed: boolOf(s["is_viewed"] ?? s["viewed"]),
                    myReaction: s["my_reaction"] as? String
                )
            }
            guard !slides.isEmpty else { return nil }
            return VCStatusRing(
                userId: uid,
                userName: uName,
                userAvatar: uAvatar,
                isMine: uid == myUserId,
                isMuted: boolOf(r["is_muted"]),
                slides: slides
            )
        }
    }

    public func postTextStatus(text: String, bgHex: String, fontIndex: Int) async throws {
        _ = try await send("POST", path: "messenger/status", body: [
            "kind": "text",
            "text": text,
            "bg_hex": bgHex,
            "font_index": fontIndex
        ])
    }

    public func postMediaStatus(fileData: Data, fileName: String, mimeType: String, caption: String) async throws {
        let kind = mimeType.lowercased().hasPrefix("video/") ? "video" : "image"
        _ = try await sendMultipart(
            path: "messenger/status",
            fields: ["kind": kind, "caption": caption],
            fileField: "file",
            fileData: fileData,
            fileName: fileName,
            mimeType: mimeType
        )
    }

    public func markStatusViewed(slideId: String) async {
        _ = try? await send("POST", path: "messenger/status/\(slideId)/view", body: [:])
    }

    public func fetchStatusViewers(slideId: String) async -> [VCStatusViewerEntry] {
        guard let res = try? await send("GET", path: "messenger/status/\(slideId)/viewers") else { return [] }
        let arr = (res["viewers"] as? [[String: Any]]) ?? (res["data"] as? [[String: Any]]) ?? []
        return arr.enumerated().map { idx, v in
            VCStatusViewerEntry(
                id: strOf(v["id"], fallback: "v-\(idx)"),
                name: strOf(v["name"] ?? v["user_name"], fallback: "VelCall Contact"),
                viewedAt: strOf(v["viewed_at"], fallback: "Recently"),
                reaction: v["reaction"] as? String
            )
        }
    }

    public func reactStatus(slideId: String, emoji: String) async {
        _ = try? await send("POST", path: "messenger/status/\(slideId)/react", body: ["reaction": emoji])
    }

    public func deleteStatus(slideId: String) async throws {
        _ = try await send("DELETE", path: "messenger/status/\(slideId)")
    }

    // MARK: - Contacts Match (1,500 chunked + fallback chain)
    public func matchContacts(phones: [String]) async throws -> [VCUser] {
        guard !phones.isEmpty else { return [] }
        var seen = Set<Int>()
        var results: [VCUser] = []
        let chunkSize = 1500
        let endpoints = ["v1/messenger/contacts/match", "v1/messenger/contacts/sync", "v1/contacts/match"]

        var offset = 0
        var anyBatchSucceeded = false
        var terminalBatchError: Error? = nil
        while offset < phones.count {
            let end = min(offset + chunkSize, phones.count)
            let batch = Array(phones[offset..<end])
            offset = end

            var responseJSON: [String: Any]? = nil
            var lastError: Error? = nil
            for ep in endpoints {
                do {
                    responseJSON = try await send("POST", path: ep, body: ["phones": batch])
                    break
                } catch {
                    lastError = error
                }
            }
            guard let res = responseJSON else {
                terminalBatchError = lastError
                continue
            }
            anyBatchSucceeded = true
            let data = (res["data"] as? [String: Any]) ?? res
            let arr = (data["matches"] as? [[String: Any]])
                ?? (data["users"] as? [[String: Any]])
                ?? (data["contacts"] as? [[String: Any]])
                ?? []
            for u in arr {
                let id = intOf(u["user_id"] ?? u["id"] ?? u["peer_id"])
                guard id > 0, !seen.contains(id) else { continue }
                seen.insert(id)
                results.append(VCUser(
                    id: id,
                    name: strOf(u["name"] ?? u["full_name"] ?? u["phone"], fallback: "VelCall User"),
                    phone: u["phone"] as? String,
                    avatar: u["avatar"] as? String,
                    isOnline: boolOf(u["is_online"]),
                    about: strOf(u["about"], fallback: "Hey there! I am using VelCall.")
                ))
            }
        }
        if !anyBatchSucceeded, let terminalBatchError {
            throw terminalBatchError
        }
        return results
    }

    // MARK: - Live Calls, Call History, Call Links & Group Calls
    public func triggerPush(event: String, targetUserId: Int?, callId: String, conversationId: Int?, isVideo: Bool) async {
        var body: [String: Any] = [
            "event": event,
            "call_id": callId,
            "video": isVideo
        ]
        if let targetUserId, targetUserId > 0 { body["target_user_id"] = targetUserId }
        if let conversationId, conversationId > 0 { body["conversation_id"] = conversationId }
        _ = try? await send("POST", path: "v1/plus/push/trigger", body: body)
    }

    public func initiateCall(conversationId: Int, calleeId: Int?, video: Bool) async throws -> String {
        var body: [String: Any] = [
            "conversation_id": conversationId,
            "video": video,
            "call_type": video ? "video" : "audio"
        ]
        if let calleeId, calleeId > 0 { body["callee_id"] = calleeId }
        let res = try await send("POST", path: "v1/calls/initiate", body: body)
        let c = (res["call"] as? [String: Any]) ?? (res["data"] as? [String: Any]) ?? res
        let cid = strOf(c["call_id"] ?? c["uuid"] ?? c["id"], fallback: "")
        if !cid.isEmpty {
            await triggerPush(
                event: "call_invite",
                targetUserId: calleeId,
                callId: cid,
                conversationId: conversationId,
                isVideo: video
            )
        }
        return cid
    }

    public func pollIncomingCall() async -> VCCallSession? {
        guard let res = try? await send("GET", path: "v1/messenger/calls/incoming") else { return nil }
        let c = (res["call"] as? [String: Any]) ?? (res["incoming_call"] as? [String: Any]) ?? (res["data"] as? [String: Any]) ?? res
        let id = strOf(c["call_id"] ?? c["uuid"] ?? c["id"], fallback: "")
        guard !id.isEmpty else { return nil }
        let status = strOf(c["status"], fallback: "ringing").lowercased()
        if ["ended", "declined", "rejected", "missed", "cancelled"].contains(status) { return nil }
        let caller = c["caller"] as? [String: Any]
        let name = strOf(caller?["name"] ?? c["caller_name"] ?? c["peer_name"], fallback: "Incoming VelCall")
        let isVideo = boolOf(c["video"] ?? c["is_video"]) || strOf(c["call_type"], fallback: "").lowercased() == "video"
        let callerId = intOf(caller?["id"] ?? c["caller_id"])
        let convId = intOf(c["conversation_id"])
        return VCCallSession(
            id: id,
            peerId: callerId > 0 ? callerId : nil,
            conversationId: convId > 0 ? convId : nil,
            peerName: name,
            isVideo: isVideo,
            isIncoming: true,
            phase: "incoming",
            connectedAt: nil,
            isCameraOn: isVideo,
            isFrontCamera: true,
            isScreenSharing: false
        )
    }

    public func acceptCall(callId: String) async throws {
        _ = try await send("POST", path: "messenger/calls/\(callId)/accept", body: [:])
    }

    public func rejectCall(callId: String) async {
        _ = try? await send("POST", path: "messenger/calls/\(callId)/reject", body: [:])
    }

    public func endCall(callId: String, calleeId: Int? = nil, conversationId: Int? = nil) async {
        _ = try? await send("POST", path: "messenger/calls/\(callId)/end", body: [:])
        await triggerPush(
            event: "call_cancel",
            targetUserId: calleeId,
            callId: callId,
            conversationId: conversationId,
            isVideo: false
        )
    }

    public func fetchCallHistory() async throws -> [VCCallLogItem] {
        let res = try await send("GET", path: "call-history")
        let arr = (res["calls"] as? [[String: Any]]) ?? (res["data"] as? [[String: Any]]) ?? []
        return arr.enumerated().map { idx, c in
            let peer = c["peer"] as? [String: Any]
            let peerId = intOf(peer?["id"] ?? c["peer_id"])
            let convId = intOf(c["conversation_id"])
            return VCCallLogItem(
                id: strOf(c["id"] ?? c["call_id"], fallback: "call-\(idx)"),
                peerId: peerId > 0 ? peerId : nil,
                conversationId: convId > 0 ? convId : nil,
                peerName: strOf(peer?["name"] ?? c["peer_name"] ?? c["title"], fallback: "VelCall Contact"),
                peerPhone: (peer?["phone"] as? String) ?? (c["peer_phone"] as? String),
                isVideo: boolOf(c["video"] ?? c["is_video"]) || strOf(c["call_type"], fallback: "").lowercased() == "video",
                direction: strOf(c["direction"] ?? c["status"], fallback: "outgoing").lowercased(),
                durationSec: intOf(c["duration_sec"] ?? c["duration"]),
                createdAt: strOf(c["created_at"], fallback: "Today")
            )
        }
    }

    public func createCallLink(isVideo: Bool) async throws -> VCCallLink {
        if let res = try? await send("POST", path: "v1/plus/call-links", body: ["video": isVideo]) {
            let d = (res["data"] as? [String: Any]) ?? res
            let code = strOf(d["code"], fallback: String(UUID().uuidString.prefix(8)).lowercased())
            let url = strOf(d["url"], fallback: "https://velcall.com/call/\(code)")
            return VCCallLink(id: code, code: code, url: url, isVideo: isVideo, createdAt: "Just now")
        }
        let fallbackCode = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(10)).lowercased()
        return VCCallLink(
            id: fallbackCode,
            code: fallbackCode,
            url: "https://velcall.com/call/\(fallbackCode)",
            isVideo: isVideo,
            createdAt: "Just now"
        )
    }

    public func createOrJoinGroupCall(code: String?, title: String, isVideo: Bool, myUser: VCUser?) async -> VCGroupCallRoom {
        let cleanCode = (code?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).uppercased()
        _ = try? await send("POST", path: "v1/plus/group-calls/join", body: [
            "code": cleanCode,
            "title": title,
            "video": isVideo
        ])
        let meParticipant = VCGroupCallParticipant(
            id: myUser?.id ?? 1,
            name: myUser?.name ?? "You",
            isMuted: false,
            isVideoOn: isVideo,
            isSpeaking: true,
            isScreenSharing: false
        )
        return VCGroupCallRoom(
            id: cleanCode,
            code: cleanCode,
            title: title,
            isVideo: isVideo,
            shareUrl: "https://velcall.com/call/\(cleanCode.lowercased())",
            participants: [meParticipant],
            startedAt: Date()
        )
    }

    public func leaveGroupCall(roomId: String) async {
        _ = try? await send("POST", path: "v1/plus/group-calls/\(roomId)/leave", body: [:])
    }

    // MARK: - Channels & Communities
    public func fetchChannels() async throws -> [VCChannel] {
        let res = try await send("GET", path: "v1/plus/channels")
        let arr = (res["channels"] as? [[String: Any]]) ?? (res["data"] as? [[String: Any]]) ?? []
        return arr.compactMap { ch in
            let id = intOf(ch["id"])
            guard id > 0 else { return nil }
            let postsRaw = (ch["posts"] as? [[String: Any]]) ?? []
            let posts = postsRaw.map { p in
                VCChannelPost(
                    id: intOf(p["id"]),
                    text: strOf(p["text"] ?? p["body"], fallback: ""),
                    mediaUrl: p["media_url"] as? String,
                    createdAt: strOf(p["created_at"], fallback: "Today"),
                    reactions: (p["reactions"] as? [String: Int]) ?? [:],
                    myReaction: p["my_reaction"] as? String
                )
            }
            return VCChannel(
                id: id,
                name: strOf(ch["name"], fallback: "Channel"),
                handle: strOf(ch["handle"], fallback: "@velcall"),
                description: strOf(ch["description"], fallback: ""),
                followersCount: intOf(ch["followers_count"]),
                isFollowing: boolOf(ch["is_following"]),
                isVerified: boolOf(ch["is_verified"]),
                isOwner: boolOf(ch["is_owner"]),
                posts: posts
            )
        }
    }

    public func toggleFollowChannel(channelId: Int, follow: Bool) async throws {
        _ = try await send("POST", path: "v1/plus/channels/\(channelId)/follow", body: ["follow": follow])
    }

    public func postToChannel(channelId: Int, text: String) async throws {
        _ = try await send("POST", path: "v1/plus/channels/\(channelId)/posts", body: ["text": text])
    }

    public func createChannel(name: String, description: String) async throws -> VCChannel {
        let res = try await send("POST", path: "v1/plus/channels", body: ["name": name, "description": description])
        let d = (res["channel"] as? [String: Any]) ?? (res["data"] as? [String: Any]) ?? res
        let id = intOf(d["id"])
        guard id > 0 else {
            throw NSError(domain: "VelCallAPI", code: 422, userInfo: [NSLocalizedDescriptionKey: "Channel creation returned invalid ID"])
        }
        return VCChannel(
            id: id,
            name: name,
            handle: "@" + name.lowercased().filter { $0.isLetter || $0.isNumber },
            description: description,
            followersCount: max(1, intOf(d["followers_count"])),
            isFollowing: true,
            isVerified: boolOf(d["is_verified"]),
            isOwner: true,
            posts: []
        )
    }

    // MARK: - Two-Step Verification PIN
    public func twoStepStatus() async -> Bool {
        guard let res = try? await send("GET", path: "v1/plus/security/two-step") else { return false }
        return boolOf(res["enabled"] ?? (res["data"] as? [String: Any])?["enabled"])
    }

    public func setTwoStepPin(pin: String, recoveryEmail: String?) async throws {
        var body: [String: Any] = ["pin": pin, "enabled": true]
        if let recoveryEmail, !recoveryEmail.isEmpty { body["recovery_email"] = recoveryEmail }
        _ = try await send("POST", path: "v1/plus/security/two-step", body: body)
    }

    public func verifyTwoStepPin(pin: String) async throws -> Bool {
        let res = try await send("POST", path: "v1/plus/security/two-step/verify", body: ["pin": pin])
        return boolOf(res["verified"] ?? res["ok"] ?? true)
    }

    public func disableTwoStepPin(pin: String) async throws {
        _ = try await send("DELETE", path: "v1/plus/security/two-step", body: ["pin": pin])
    }

    // MARK: - Shared VelCall Plus API (50%-Off Plans + Ghost/Stealth + LOCK-194 One-Time Stripe Checkout)
    public func fetchPlusPlans() async throws -> [VCPlusPlan] {
        let res = try await send("GET", path: "v1/plus/plans")
        let arr = (res["plans"] as? [[String: Any]]) ?? []
        return arr.map { p in
            VCPlusPlan(
                code: strOf(p["code"], fallback: "free"),
                name: strOf(p["name"], fallback: "VelCall"),
                priceUsd: (p["price_usd"] as? Double) ?? Double(intOf(p["price_usd"])),
                priceAed: intOf(p["price_aed"]),
                interval: strOf(p["interval"], fallback: "month"),
                savingsBadge: p["savings_badge"] as? String,
                features: (p["features"] as? [String]) ?? []
            )
        }
    }

    public func fetchPrivacy() async throws -> VCPlusPrivacy {
        let res = try await send("GET", path: "v1/plus/privacy")
        let p = (res["privacy"] as? [String: Any]) ?? res
        return VCPlusPrivacy(
            hideBlueTicks: boolOf(p["hide_blue_ticks"]),
            hideOnline: boolOf(p["hide_online"]),
            hideTyping: boolOf(p["hide_typing"]),
            antiDeleteVault: boolOf(p["anti_delete_vault"]),
            appPinEnabled: boolOf(p["app_pin_enabled"])
        )
    }

    public func updatePrivacy(key: String, value: Bool) async throws {
        _ = try await send("PUT", path: "v1/plus/privacy", body: [key: value])
    }

    public func updateAutoReply(enabled: Bool, text: String) async throws {
        _ = try await send("POST", path: "v1/plus/auto-reply", body: ["enabled": enabled, "message": text])
    }

    public func createPlusCheckout(planCode: String) async throws -> URL? {
        let res = try await send("POST", path: "v1/plus/checkout", body: ["plan_code": planCode])
        guard let str = res["checkout_url"] as? String, str.hasPrefix("https://") else { return nil }
        return URL(string: str)
    }

    public func verifyPlusCheckout(sessionId: String) async throws -> Bool {
        let res = try await send("GET", path: "v1/plus/checkout/verify", query: ["session_id": sessionId])
        return boolOf(res["activated"])
    }

    public func registerApnsToken(_ token: String) async {
        _ = try? await send("POST", path: "device-token", body: [
            "device_token": token,
            "platform": "ios",
            "app": "velcall"
        ])
    }

    // MARK: - Trust & Safety (Throwing on Non-2xx so UI never shows false success toasts!)
    public func reportContent(conversationId: Int, messageId: Int?, reason: String) async throws {
        var body: [String: Any] = [
            "conversation_id": conversationId,
            "reason": reason
        ]
        if let messageId, messageId > 0 { body["message_id"] = messageId }
        _ = try await send("POST", path: "v1/chat/report", body: body)
    }

    public func blockPeer(peerId: Int?, conversationId: Int) async throws {
        var body: [String: Any] = ["conversation_id": conversationId]
        if let peerId, peerId > 0 { body["peer_id"] = peerId }
        _ = try await send("POST", path: "v1/chat/block", body: body)
    }

    public func deleteAccount() async throws {
        _ = try await send("DELETE", path: "v1/account")
    }

    public func pingHealthLatencyMs() async -> Int? {
        let start = DispatchTime.now().uptimeNanoseconds
        guard (try? await send("GET", path: "v1/plus/plans")) != nil else { return nil }
        let elapsed = (DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        return Int(elapsed)
    }

    // MARK: - Helpers
    private func intOf(_ v: Any?) -> Int {
        if let n = v as? Int { return n }
        if let n = v as? Double { return Int(n) }
        if let s = v as? String, let n = Int(s) { return n }
        return 0
    }

    private func strOf(_ v: Any?, fallback: String) -> String {
        if let s = v as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return s }
        return fallback
    }

    private func boolOf(_ v: Any?) -> Bool {
        if let b = v as? Bool { return b }
        if let n = v as? Int { return n != 0 }
        if let s = v as? String { return ["1", "true", "yes"].contains(s.lowercased()) }
        return false
    }
}
