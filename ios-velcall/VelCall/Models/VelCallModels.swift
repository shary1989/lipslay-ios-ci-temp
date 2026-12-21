import Foundation

public struct VCUser: Codable, Identifiable, Equatable, Sendable {
    public let id: Int
    public let name: String
    public let phone: String?
    public let avatar: String?
    public let isOnline: Bool

    public init(id: Int, name: String, phone: String? = nil, avatar: String? = nil, isOnline: Bool = false) {
        self.id = id
        self.name = name
        self.phone = phone
        self.avatar = avatar
        self.isOnline = isOnline
    }
}

public struct VCConversation: Codable, Identifiable, Equatable, Sendable {
    public let id: Int
    public let title: String
    public let isGroup: Bool
    public let peerId: Int?
    public let peerPhone: String?
    public let isOnline: Bool
    public let lastMessage: String
    public let lastMessageAt: String
    public let unreadCount: Int
    public let isPinned: Bool
}

public struct VCMessage: Codable, Identifiable, Equatable, Sendable {
    public let id: Int
    public let conversationId: Int
    public let senderId: Int
    public let isMine: Bool
    public let text: String
    public let attachmentUrl: String?
    public let createdAt: String
    public let isRead: Bool
}

public struct VCPlusPlan: Codable, Identifiable, Equatable, Sendable {
    public var id: String { code }
    public let code: String
    public let name: String
    public let priceUsd: Double
    public let priceAed: Int
    public let interval: String
    public let savingsBadge: String?
    public let features: [String]
}

public struct VCPlusPrivacy: Codable, Equatable, Sendable {
    public var hideBlueTicks: Bool
    public var hideOnline: Bool
    public var hideTyping: Bool
    public var antiDeleteVault: Bool
    public var appPinEnabled: Bool

    public static let `default` = VCPlusPrivacy(
        hideBlueTicks: false,
        hideOnline: false,
        hideTyping: false,
        antiDeleteVault: false,
        appPinEnabled: false
    )
}

public struct VCCallSession: Identifiable, Equatable, Sendable {
    public let id: String
    public let peerName: String
    public let isVideo: Bool
    public let isIncoming: Bool
    public var phase: String // calling | ringing | incoming | connecting | connected
}
