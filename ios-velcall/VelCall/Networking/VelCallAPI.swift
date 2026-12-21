import Foundation

public enum VelCallAPIError: LocalizedError {
    case invalidURL
    case httpError(Int, String)
    case planRequired(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid VelCall URL"
        case .httpError(let code, let msg): return msg.isEmpty ? "Request failed (HTTP \(code))" : msg
        case .planRequired(let msg): return msg
        }
    }
}

public final class VelCallAPI: @unchecked Sendable {
    public static let shared = VelCallAPI()
    public let baseURL = "https://velcall.com/api/"
    private let session: URLSession
    private let tokenLock = NSLock()
    private var _token: String?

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
        self.session = URLSession(configuration: cfg)
    }

    private func send(
        _ method: String,
        path: String,
        body: [String: Any]? = nil,
        query: [String: String]? = nil
    ) async throws -> [String: Any] {
        var comps = URLComponents(string: baseURL + path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
        if let query, !query.isEmpty {
            comps?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = comps?.url else { throw VelCallAPIError.invalidURL }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("velcall", forHTTPHeaderField: "X-App-Brand")
        if let token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]

        if code == 403, (json["code"] as? String) == "plan_required" {
            throw VelCallAPIError.planRequired((json["message"] as? String) ?? "Requires VelCall Plus (AED 9/mo)")
        }
        guard (200..<300).contains(code) else {
            let msg = (json["message"] as? String) ?? (json["error"] as? String) ?? ""
            throw VelCallAPIError.httpError(code, msg)
        }
        return json
    }

    // MARK: - Auth
    public func sendOtp(phone: String, name: String?) async throws {
        var payload: [String: Any] = ["phone": phone]
        if let name, !name.trimmingCharacters(in: .whitespaces).isEmpty {
            payload["name"] = name.trimmingCharacters(in: .whitespaces)
        }
        _ = try await send("POST", path: "auth/phone/send-otp", body: payload)
    }

    public func verifyOtp(phone: String, code: String, name: String?) async throws -> (token: String, user: VCUser) {
        var payload: [String: Any] = ["phone": phone, "otp": code, "code": code]
        if let name, !name.trimmingCharacters(in: .whitespaces).isEmpty {
            payload["name"] = name.trimmingCharacters(in: .whitespaces)
        }
        let res = try await send("POST", path: "auth/phone/verify-otp", body: payload)
        let data = (res["data"] as? [String: Any]) ?? res
        let tok = (data["token"] as? String) ?? (res["token"] as? String) ?? ""
        let u = (data["user"] as? [String: Any]) ?? (res["user"] as? [String: Any]) ?? [:]
        let user = VCUser(
            id: intOf(u["id"]),
            name: strOf(u["name"], fallback: "VelCall User"),
            phone: u["phone"] as? String,
            avatar: u["avatar"] as? String,
            isOnline: true
        )
        return (tok, user)
    }

    // MARK: - Conversations & Messages
    public func listConversations() async throws -> [VCConversation] {
        let res = try await send("GET", path: "v1/chat/conversations")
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
            let preview = strOf(lastObj?["message"] ?? lastObj?["text"] ?? item["last_message"], fallback: "")
            return VCConversation(
                id: id,
                title: title,
                isGroup: isGroup,
                peerId: peer.map { intOf($0["id"]) },
                peerPhone: peer?["phone"] as? String,
                isOnline: boolOf(peer?["is_online"] ?? item["is_online"]),
                lastMessage: preview,
                lastMessageAt: strOf(item["last_message_at"] ?? item["updated_at"], fallback: ""),
                unreadCount: intOf(item["unread_count"]),
                isPinned: boolOf(item["is_pinned"])
            )
        }
    }

    public func openDirect(peerId: Int) async throws -> Int {
        let res = try await send("POST", path: "v1/chat/conversations", body: ["peer_id": peerId, "type": "direct"])
        let conv = (res["conversation"] as? [String: Any]) ?? (res["data"] as? [String: Any]) ?? res
        return intOf(conv["id"])
    }

    public func listMessages(conversationId: Int, myUserId: Int) async throws -> [VCMessage] {
        let res = try await send("GET", path: "v1/chat/conversations/\(conversationId)/messages", query: ["per_page": "30"])
        let raw = (res["messages"] as? [[String: Any]])
            ?? ((res["data"] as? [String: Any])?["data"] as? [[String: Any]])
            ?? (res["data"] as? [[String: Any]])
            ?? []
        return raw.compactMap { m in
            let id = intOf(m["id"])
            guard id > 0 else { return nil }
            let senderId = intOf(m["sender_id"] ?? m["user_id"])
            return VCMessage(
                id: id,
                conversationId: conversationId,
                senderId: senderId,
                isMine: senderId == myUserId,
                text: strOf(m["message"] ?? m["body"] ?? m["text"], fallback: ""),
                attachmentUrl: m["attachment_url"] as? String,
                createdAt: strOf(m["created_at"], fallback: ""),
                isRead: m["read_at"] != nil && !(m["read_at"] is NSNull)
            )
        }.sorted { $0.id < $1.id }
    }

    public func sendText(conversationId: Int, text: String) async throws {
        _ = try await send("POST", path: "v1/chat/conversations/\(conversationId)/messages", body: ["message": text])
    }

    public func deleteMessage(messageId: Int) async throws {
        _ = try await send("DELETE", path: "v1/chat/messages/\(messageId)")
    }

    public func react(messageId: Int, emoji: String) async throws {
        _ = try await send("POST", path: "v1/chat/messages/\(messageId)/reaction", body: ["reaction": emoji])
    }

    /// 131x faster read endpoint on Lipslay S1 shared API.
    public func fastRead(conversationId: Int, suppress: Bool = false) async {
        _ = try? await send("POST", path: "v1/plus/fast-read/\(conversationId)", body: ["suppress_read_receipt": suppress])
    }

    // MARK: - Contacts Match
    public func matchContacts(phones: [String]) async throws -> [VCUser] {
        guard !phones.isEmpty else { return [] }
        let res = try await send("POST", path: "v1/messenger/contacts/match", body: ["phones": phones])
        let data = (res["data"] as? [String: Any]) ?? res
        let arr = (data["matches"] as? [[String: Any]])
            ?? (data["users"] as? [[String: Any]])
            ?? (data["contacts"] as? [[String: Any]])
            ?? []
        return arr.compactMap { u in
            let id = intOf(u["user_id"] ?? u["id"] ?? u["peer_id"])
            guard id > 0 else { return nil }
            return VCUser(
                id: id,
                name: strOf(u["name"] ?? u["full_name"] ?? u["phone"], fallback: "VelCall User"),
                phone: u["phone"] as? String,
                avatar: u["avatar"] as? String,
                isOnline: boolOf(u["is_online"])
            )
        }
    }

    // MARK: - Live Calls
    public func initiateCall(conversationId: Int, calleeId: Int?, video: Bool) async throws -> String {
        var body: [String: Any] = [
            "conversation_id": conversationId,
            "video": video,
            "call_type": video ? "video" : "audio"
        ]
        if let calleeId, calleeId > 0 { body["callee_id"] = calleeId }
        let res = try await send("POST", path: "v1/calls/initiate", body: body)
        let c = (res["call"] as? [String: Any]) ?? (res["data"] as? [String: Any]) ?? res
        return strOf(c["call_id"] ?? c["uuid"] ?? c["id"], fallback: "")
    }

    public func pollIncomingCall() async -> VCCallSession? {
        guard let res = try? await send("GET", path: "v1/messenger/calls/incoming") else { return nil }
        let c = (res["call"] as? [String: Any]) ?? (res["incoming_call"] as? [String: Any]) ?? (res["data"] as? [String: Any]) ?? res
        let id = strOf(c["call_id"] ?? c["uuid"] ?? c["id"], fallback: "")
        guard !id.isEmpty else { return nil }
        let status = strOf(c["status"], fallback: "ringing").lowercased()
        if ["ended", "declined", "missed", "cancelled"].contains(status) { return nil }
        let caller = c["caller"] as? [String: Any]
        let name = strOf(caller?["name"] ?? c["caller_name"], fallback: "Incoming VelCall")
        let isVideo = boolOf(c["video"]) || strOf(c["call_type"], fallback: "").lowercased() == "video"
        return VCCallSession(id: id, peerName: name, isVideo: isVideo, isIncoming: true, phase: "incoming")
    }

    public func acceptCall(callId: String) async throws {
        _ = try await send("POST", path: "messenger/calls/\(callId)/accept", body: [:])
    }

    public func rejectCall(callId: String) async {
        _ = try? await send("POST", path: "messenger/calls/\(callId)/reject", body: [:])
    }

    public func endCall(callId: String) async {
        _ = try? await send("POST", path: "messenger/calls/\(callId)/end", body: [:])
    }

    // MARK: - Shared VelCall Plus API (50%-Off Plans + Ghost/Stealth + Stripe Checkout)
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

    public func reportContent(conversationId: Int, messageId: Int?, reason: String) async {
        var body: [String: Any] = [
            "conversation_id": conversationId,
            "reason": reason
        ]
        if let messageId, messageId > 0 { body["message_id"] = messageId }
        _ = try? await send("POST", path: "v1/chat/report", body: body)
    }

    public func blockPeer(peerId: Int?, conversationId: Int) async {
        var body: [String: Any] = ["conversation_id": conversationId]
        if let peerId, peerId > 0 { body["peer_id"] = peerId }
        _ = try? await send("POST", path: "v1/chat/block", body: body)
    }

    public func deleteAccount() async {
        _ = try? await send("DELETE", path: "v1/account")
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
