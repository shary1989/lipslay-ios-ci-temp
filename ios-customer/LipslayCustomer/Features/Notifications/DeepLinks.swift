import Foundation
import Combine

/// Deep-link buses mirroring `CustomerPush.kt` (`ChatDeepLinkBus`,
/// `IncomingCallDeepLinkBus`, `OrderDeepLinkBus`). FCM/PushKit handlers stash a
/// pending link and the SwiftUI root consumes it.

struct ChatDeepLink {
    let chatUuid: String
}

struct IncomingCallDeepLink {
    let callId: String
    let chatUuid: String
    let video: Bool
    let callerName: String
}

struct OrderDeepLink {
    let orderId: Int
}

struct ExpertsDeepLink {
    let query: String
    let categorySlug: String
    var expertId: Int = 0
    var forGender: String = ""
}

struct ReelDeepLink {
    let reelId: Int
}

struct WalletDeepLink {
    let openRewards: Bool
}

struct OAuthTokenDeepLink {
    let token: String
}

final class DeepLinkBus<T> {
    private var pending: T?
    @Published var tick = 0

    func stash(_ value: T?) {
        guard let value = value else { return }
        pending = value
        tick += 1
    }

    func consume() -> T? {
        let p = pending
        pending = nil
        return p
    }
}

enum DeepLinks {
    static let chat = DeepLinkBus<ChatDeepLink>()
    static let incomingCall = DeepLinkBus<IncomingCallDeepLink>()
    static let order = DeepLinkBus<OrderDeepLink>()
    static let experts = DeepLinkBus<ExpertsDeepLink>()
    static let reel = DeepLinkBus<ReelDeepLink>()
    static let wallet = DeepLinkBus<WalletDeepLink>()
    static let hamsafar = DeepLinkBus<Bool>()
    static let referralCode = DeepLinkBus<String>()
    static let oauthToken = DeepLinkBus<OAuthTokenDeepLink>()
    static let tabSelection = DeepLinkBus<Int>()
    static let loginGate = DeepLinkBus<Bool>()
    static let callLinkCode = DeepLinkBus<String>()
    static let clickToChatTarget = DeepLinkBus<String>()
    static let socialOAuthCallback = DeepLinkBus<URL>()

    /// Parses and dispatches `lipslay://...` and `https://lipslay.ae/...` deep links across the 4-tab customer app
    /// (`#0 💬 Chats` | `#1 ✨ Lipslay AI` | `#2 🎥 Reels` | `#3 📞 Calls & Me`).
    @discardableResult
    static func handle(url: URL) -> Bool {
        let scheme = (url.scheme ?? "").lowercased()
        let host = (url.host ?? "").lowercased()
        guard scheme == "lipslay" || host.contains("lipslay.ae") else { return false }

        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryItems = comps?.queryItems ?? []
        func q(_ name: String) -> String {
            queryItems.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })?.value ?? ""
        }

        // Handle mobile web OAuth token callback (`lipslay://auth?token=...`)
        let authToken = q("token").isEmpty ? q("access_token") : q("token")
        if !authToken.isEmpty && (host == "auth" || url.path.lowercased().contains("auth")) {
            oauthToken.stash(OAuthTokenDeepLink(token: authToken))
            return true
        }

        // Handle social OAuth callback (`lipslay://social-callback?...`)
        if host == "social-callback" || url.path.lowercased().contains("social-callback") {
            socialOAuthCallback.stash(url)
            return true
        }

        let segments = ([scheme == "lipslay" ? host : ""] + url.pathComponents.filter { $0 != "/" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let head = (segments.first ?? "").lowercased()
        let second = segments.count > 1 ? segments[1] : ""

        // Handle WhatsApp-style Call Links (`https://lipslay.ae/api/v1/calls/open/{code}`, `lipslay://call-link/{code}`, `?join_call={code}`)
        let joinCallCode = q("join_call")
        if !joinCallCode.isEmpty {
            tabSelection.stash(3)
            callLinkCode.stash(joinCallCode)
            return true
        }
        if head == "call-link" && !second.isEmpty {
            tabSelection.stash(3)
            callLinkCode.stash(second)
            return true
        }
        if let openIdx = segments.firstIndex(where: { $0.lowercased() == "open" }),
           openIdx > 0,
           segments[openIdx - 1].lowercased() == "calls",
           openIdx + 1 < segments.count {
            tabSelection.stash(3)
            callLinkCode.stash(segments[openIdx + 1])
            return true
        }

        // Handle Click-to-Chat links (`https://lipslay.ae/c/{phone_or_code}` or `lipslay://c/{target}`)
        if head == "c" && !second.isEmpty {
            tabSelection.stash(0)
            clickToChatTarget.stash(second)
            return true
        }

        let callId = q("call_id")
        if head == "call" || !callId.isEmpty {
            let cid = !callId.isEmpty ? callId : second
            if !cid.isEmpty {
                incomingCall.stash(
                    IncomingCallDeepLink(
                        callId: cid,
                        chatUuid: q("chat_uuid"),
                        video: q("video") == "1" || q("video").lowercased() == "true",
                        callerName: q("caller_name")
                    )
                )
                return true
            }
            tabSelection.stash(3)
            return true
        }

        let chatUuid = !q("chat_uuid").isEmpty ? q("chat_uuid") : (["chat", "chats", "messenger"].contains(head) ? second : "")
        if ["chat", "chats", "messenger"].contains(head) || !chatUuid.isEmpty {
            tabSelection.stash(0)
            if !chatUuid.isEmpty {
                chat.stash(ChatDeepLink(chatUuid: chatUuid))
            }
            return true
        }

        if ["ai", "concierge", "assistant"].contains(head) {
            tabSelection.stash(1)
            return true
        }

        if ["expert", "experts", "staff", "specialist"].contains(head) {
            let eid = Int(second) ?? Int(q("expert_id")) ?? 0
            experts.stash(ExpertsDeepLink(query: q("q"), categorySlug: q("category"), expertId: eid))
            return true
        }

        if head == "hamsafar" || head == "matrimony" {
            tabSelection.stash(3)
            hamsafar.stash(true)
            return true
        }

        let explicitRef = q("ref").isEmpty ? q("referral_code") : q("ref")
        if head == "r" || head == "ref" || head == "referral" || !explicitRef.isEmpty {
            let candidate = !explicitRef.isEmpty ? explicitRef : second
            let cleanCode = candidate.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if !cleanCode.isEmpty {
                UserDefaults.standard.set(cleanCode, forKey: "pending_referral_code")
                referralCode.stash(cleanCode)
                if !SessionStore.shared.isLoggedIn {
                    loginGate.stash(true)
                }
            }
            return true
        }

        if head == "reel" || head == "reels" || head == "videos" {
            tabSelection.stash(2)
            if let rid = Int(second) ?? Int(q("reel_id")), rid > 0 {
                reel.stash(ReelDeepLink(reelId: rid))
            }
            return true
        }

        if ["order", "orders", "booking", "bookings"].contains(head) || !q("order_id").isEmpty {
            let oid = Int(second) ?? Int(q("order_id")) ?? 0
            if oid > 0 {
                order.stash(OrderDeepLink(orderId: oid))
            } else {
                tabSelection.stash(3)
            }
            return true
        }

        if head == "wallet" || head == "rewards" || head == "power-pass" {
            tabSelection.stash(3)
            wallet.stash(WalletDeepLink(openRewards: head != "wallet"))
            return true
        }

        if head == "profile" || head == "me" || head == "account" || head == "calls" {
            tabSelection.stash(3)
            return true
        }

        if head == "login" || head == "signin" {
            loginGate.stash(true)
            return true
        }

        tabSelection.stash(0)
        return true
    }
}
