import Foundation

/// A single ICE server (parity with `:core-chat` `CallSession.kt` `IceServer`).
struct IceServer {
    let urlList: [String]
    let username: String?
    let credential: String?

    var urls: String { urlList.first ?? "" }

    init(urls: String, username: String?, credential: String?) {
        let normalized = Self.normalizeIceUrl(urls)
        self.urlList = normalized.map { [$0] } ?? []
        self.username = username
        self.credential = credential
    }

    init(urlList: [String], username: String?, credential: String?) {
        self.urlList = urlList.compactMap { Self.normalizeIceUrl($0) }
        self.username = username
        self.credential = credential
    }

    private static let blockedCloudflareTurnHosts: Set<String> = [
        "lipslay.ae",
        "www.lipslay.ae",
        "lipslay.com",
        "www.lipslay.com"
    ]

    /// Extracts the hostname from a `turn:` / `turns:` / `stun:` / `stuns:` URI and rejects Cloudflare-proxied apex domains.
    static func isBlockedCloudflareTurnUri(_ rawUri: String) -> Bool {
        var rest = rawUri.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["turns:", "turn:", "stuns:", "stun:", "tls://", "tcp://", "udp://"] {
            if rest.hasPrefix(prefix) {
                rest = String(rest.dropFirst(prefix.count))
                break
            }
        }
        while rest.hasPrefix("/") {
            rest.removeFirst()
        }
        if let atIdx = rest.lastIndex(of: "@") {
            rest = String(rest[rest.index(after: atIdx)...])
        }
        let hostPart = rest
            .components(separatedBy: CharacterSet(charactersIn: ":?/"))
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return blockedCloudflareTurnHosts.contains(hostPart)
    }

    /// LOCK-07: Normalize CoTURN `tcp://` and `tls://` prefixes to standard WebRTC `turn:` / `turns:` URIs
    /// and filter out Cloudflare-proxied apex domains (`lipslay.ae` / `lipslay.com`).
    static func normalizeIceUrl(_ raw: String) -> String? {
        let u = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !u.isEmpty else { return nil }
        guard !isBlockedCloudflareTurnUri(u) else { return nil }
        let lower = u.lowercased()
        if lower.hasPrefix("tcp://") {
            let rest = String(u.dropFirst("tcp://".count))
            return rest.contains("?") ? "turn:\(rest)" : "turn:\(rest)?transport=tcp"
        }
        if lower.hasPrefix("tls://") {
            let rest = String(u.dropFirst("tls://".count))
            return rest.contains("?") ? "turns:\(rest)" : "turns:\(rest)?transport=tcp"
        }
        return u
    }
}

/// An active/incoming messenger call session.
/// STUN/TURN defaults mirror `CallSession.defaultIceServers()` and honor
/// Production Lock (LOCK-04): Direct CoTURN on `turn.livekit.lipslay.ae` & `46.224.219.190` (`3479`/`8443`/`443`).
struct CallSession {
    let callId: String
    let chatUuid: String
    let video: Bool
    let callerName: String
    var peerAvatar: String = ""
    var isCaller: Bool = false
    let signaling: String
    let iceServers: [IceServer]
    let livekitToken: String?
    let livekitUrl: String?
    var offerSdp: String? = nil
    var calleeRinging: Bool = false

    static func defaultTurnServers() -> [IceServer] {
        [
            IceServer(urls: "turns:turn.livekit.lipslay.ae:8443?transport=tcp", username: nil, credential: nil),
            IceServer(urls: "turns:turn.livekit.lipslay.ae:8443?transport=udp", username: nil, credential: nil),
            IceServer(urls: "turn:46.224.219.190:443?transport=udp", username: nil, credential: nil),
            IceServer(urls: "turn:46.224.219.190:3479?transport=udp", username: nil, credential: nil),
            IceServer(urls: "turn:46.224.219.190:3479?transport=tcp", username: nil, credential: nil),
        ]
    }

    static func defaultIceServers() -> [IceServer] {
        [
            IceServer(urls: "stun:stun.l.google.com:19302", username: nil, credential: nil),
            IceServer(urls: "stun:stun1.l.google.com:19302", username: nil, credential: nil),
            IceServer(urls: "stun:stun.cloudflare.com:3478", username: nil, credential: nil),
        ] + defaultTurnServers()
    }

    static func parseIceServers(_ rawList: [LipslayJSON]) -> [IceServer] {
        var parsed: [IceServer] = []
        for s in rawList {
            let user = s.string("username").isEmpty ? nil : s.string("username")
            let credRaw = s.string("credential", default: s.string("password"))
            let cred = credRaw.isEmpty ? nil : credRaw
            let rawUrls = !s.stringArray("urls").isEmpty ? s.stringArray("urls") : s.stringArray("uris")
            let arrayUrls = rawUrls.filter { !IceServer.isBlockedCloudflareTurnUri($0) }
            if !arrayUrls.isEmpty {
                let server = IceServer(urlList: arrayUrls, username: user, credential: cred)
                if !server.urlList.isEmpty {
                    parsed.append(server)
                }
            } else if rawUrls.isEmpty {
                let single = s.string("urls", default: s.string("url"))
                if !single.isEmpty && !IceServer.isBlockedCloudflareTurnUri(single) {
                    let server = IceServer(urls: single, username: user, credential: cred)
                    if !server.urlList.isEmpty {
                        parsed.append(server)
                    }
                }
            }
        }
        return parsed
    }

    /// LOCK-136 Parity: Strictly resolves `isCaller` and picks `callee_name` when `isCaller == true`
    /// and `caller_name` when `isCaller == false` so the call screen never shows the user's own name.
    static func from(
        _ json: LipslayJSON,
        fallbackChatUuid: String = "",
        fallbackPeerName: String = "",
        currentUserId: Int = SessionStore.shared.userId
    ) -> CallSession {
        let callObj = json.json("call").raw != nil ? json.json("call") : json
        let callId = callObj.string("call_id").isEmpty ? callObj.string("id", default: json.string("call_id")) : callObj.string("call_id")
        let rawIceJson = callObj.jsonArray("ice_servers").isEmpty ? json.jsonArray("ice_servers") : callObj.jsonArray("ice_servers")
        let parsedIce = parseIceServers(rawIceJson)
        let ice = parsedIce.isEmpty ? defaultIceServers() : parsedIce

        let callerId = callObj.int("caller_id", default: json.int("caller_id"))
        let isCaller: Bool
        if callObj.value("is_caller").raw != nil {
            isCaller = callObj.bool("is_caller")
        } else if json.value("is_caller").raw != nil {
            isCaller = json.bool("is_caller")
        } else if currentUserId > 0 && callerId > 0 {
            isCaller = (callerId == currentUserId)
        } else {
            isCaller = !fallbackPeerName.isEmpty
        }

        let peerObj = callObj.json("peer").raw != nil ? callObj.json("peer") : json.json("peer")
        let explicitPeerName = callObj.string("peer_name", default: json.string("peer_name", default: peerObj.string("name")))
        let resolvedPeerName: String
        if !explicitPeerName.isEmpty {
            resolvedPeerName = explicitPeerName
        } else if isCaller {
            let callee = callObj.string("callee_name", default: json.string("callee_name", default: callObj.string("receiver_name")))
            resolvedPeerName = !callee.isEmpty ? callee : (!fallbackPeerName.isEmpty ? fallbackPeerName : "Lipslay Specialist")
        } else {
            let caller = callObj.string("caller_name", default: json.string("caller_name", default: callObj.string("caller")))
            resolvedPeerName = !caller.isEmpty ? caller : (!fallbackPeerName.isEmpty ? fallbackPeerName : "Incoming Call")
        }

        let resolvedAvatar = callObj.string(
            "peer_avatar",
            default: peerObj.string("avatar", default: isCaller ? callObj.string("callee_avatar") : callObj.string("caller_avatar"))
        )
        let resolvedChatUuid = callObj.string("chat_uuid").isEmpty
            ? (callObj.string("conversation_uuid").isEmpty
                ? (json.string("chat_uuid").isEmpty
                    ? (json.string("conversation_uuid").isEmpty
                        ? (callObj.string("uuid").isEmpty ? fallbackChatUuid : callObj.string("uuid"))
                        : json.string("conversation_uuid"))
                    : json.string("chat_uuid"))
                : callObj.string("conversation_uuid"))
            : callObj.string("chat_uuid")

        let rawOffer = callObj.string("offer_sdp", default: json.string("offer_sdp", default: callObj.json("offer").string("sdp")))
        let cleanOffer = (rawOffer.isEmpty || rawOffer == "null") ? nil : rawOffer

        let isVid = callObj.bool(
            "video",
            default: callObj.bool(
                "is_video",
                default: json.bool("video", default: callObj.string("kind").lowercased() == "video")
            )
        )
        let calleeRinging = callObj.bool("callee_ringing", default: json.bool("callee_ringing"))

        return CallSession(
            callId: callId,
            chatUuid: resolvedChatUuid,
            video: isVid,
            callerName: resolvedPeerName,
            peerAvatar: resolvedAvatar,
            isCaller: isCaller,
            signaling: callObj.string("signaling").isEmpty ? "http" : callObj.string("signaling"),
            iceServers: ice,
            livekitToken: callObj.string("livekit_token").isEmpty ? nil : callObj.string("livekit_token"),
            livekitUrl: callObj.string("livekit_url").isEmpty ? nil : callObj.string("livekit_url"),
            offerSdp: cleanOffer,
            calleeRinging: calleeRinging
        )
    }
}
