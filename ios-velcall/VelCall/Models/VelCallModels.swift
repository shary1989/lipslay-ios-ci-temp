//
//  VelCallModels.swift
//  VelCall
//
//  Domain models shared across the VelCall client (iOS 16.0+).
//  Zero external dependencies — Foundation only.
//

import Foundation

// MARK: - User

public struct VCUser: Codable, Equatable, Sendable, Identifiable {
    public var id: Int
    public var name: String
    public var phone: String?
    public var avatar: String?
    public var isOnline: Bool
    public var about: String
    public var lastSeen: String?

    public init(
        id: Int = 0,
        name: String = "",
        phone: String? = nil,
        avatar: String? = nil,
        isOnline: Bool = false,
        about: String = "",
        lastSeen: String? = nil
    ) {
        self.id = id
        self.name = name
        self.phone = phone
        self.avatar = avatar
        self.isOnline = isOnline
        self.about = about
        self.lastSeen = lastSeen
    }
}

// MARK: - Inbox Filter

public enum VCInboxFilter: String, CaseIterable, Codable, Sendable {
    case all
    case unread
    case favourites
    case groups
    case locked
}

// MARK: - Message Kind

public enum VCMessageKind: String, Codable, Sendable {
    case text
    case image
    case video
    case voice
    case videoNote
    case document
    case poll
    case event
    case location
    case contact
    case viewOnce
    case sticker
    case callLog
}

// MARK: - Poll

public struct VCPollOption: Codable, Identifiable, Equatable, Sendable {
    public var id: Int
    public var text: String
    public var votes: Int
    public var isSelected: Bool

    public init(
        id: Int = 0,
        text: String = "",
        votes: Int = 0,
        isSelected: Bool = false
    ) {
        self.id = id
        self.text = text
        self.votes = votes
        self.isSelected = isSelected
    }
}

public struct VCPollPayload: Codable, Equatable, Sendable {
    public var question: String
    public var options: [VCPollOption]
    public var allowMultiple: Bool

    public init(
        question: String = "",
        options: [VCPollOption] = [],
        allowMultiple: Bool = false
    ) {
        self.question = question
        self.options = options
        self.allowMultiple = allowMultiple
    }
}

// MARK: - Event

public struct VCEventPayload: Codable, Equatable, Sendable {
    public var title: String
    public var startsAt: String
    public var location: String
    public var isGoing: Bool
    public var goingCount: Int

    public init(
        title: String = "",
        startsAt: String = "",
        location: String = "",
        isGoing: Bool = false,
        goingCount: Int = 0
    ) {
        self.title = title
        self.startsAt = startsAt
        self.location = location
        self.isGoing = isGoing
        self.goingCount = goingCount
    }
}

// MARK: - Location

public struct VCLocationPayload: Codable, Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var label: String
    public var address: String?
    public var liveExpiresAt: String?

    public init(
        latitude: Double = 0,
        longitude: Double = 0,
        label: String = "",
        address: String? = nil,
        liveExpiresAt: String? = nil
    ) {
        self.latitude = latitude
        self.longitude = longitude
        self.label = label
        self.address = address
        self.liveExpiresAt = liveExpiresAt
    }
}

// MARK: - Link Preview & Stickers

public struct VCLinkPreview: Codable, Equatable, Sendable {
    public var url: String
    public var title: String
    public var description: String?
    public var imageUrl: String?
    public var siteName: String?
    public var domain: String?

    public init(
        url: String = "",
        title: String = "",
        description: String? = nil,
        imageUrl: String? = nil,
        siteName: String? = nil,
        domain: String? = nil
    ) {
        self.url = url
        self.title = title
        self.description = description
        self.imageUrl = imageUrl
        self.siteName = siteName
        self.domain = domain
    }
}

public struct VCStickerGifItem: Codable, Equatable, Sendable, Identifiable {
    public var id: String { "\(kind):\(url):\(label)" }
    public var kind: String
    public var url: String
    public var label: String
    public var pack: String

    public init(
        kind: String = "sticker",
        url: String = "",
        label: String = "",
        pack: String = "Atelier"
    ) {
        self.kind = kind
        self.url = url
        self.label = label
        self.pack = pack
    }
}

// MARK: - Contact Card

public struct VCContactPayload: Codable, Equatable, Sendable {
    public var name: String
    public var phone: String
    public var userId: Int?

    public init(
        name: String = "",
        phone: String = "",
        userId: Int? = nil
    ) {
        self.name = name
        self.phone = phone
        self.userId = userId
    }
}

// MARK: - Reaction

public struct VCReactionItem: Codable, Identifiable, Equatable, Sendable {
    public var id: String { emoji }
    public var emoji: String
    public var count: Int
    public var reactedByMe: Bool

    public init(
        emoji: String = "",
        count: Int = 0,
        reactedByMe: Bool = false
    ) {
        self.emoji = emoji
        self.count = count
        self.reactedByMe = reactedByMe
    }
}

// MARK: - Message

public struct VCMessage: Codable, Equatable, Sendable, Identifiable {
    public var id: Int
    public var clientUuid: String
    public var conversationId: Int
    public var senderId: Int
    public var senderName: String
    public var isMine: Bool
    public var kind: VCMessageKind
    public var text: String
    public var attachmentUrl: String?
    public var mediaUrls: [String]
    public var createdAt: String
    public var isRead: Bool
    public var isDelivered: Bool
    public var isFailed: Bool
    public var isStarred: Bool
    public var isPinned: Bool
    public var isEdited: Bool
    public var isDeletedForEveryone: Bool
    public var isViewOnce: Bool
    public var isViewOnceOpened: Bool
    public var scheduledAt: String?
    public var replyToId: Int?
    public var replyToSender: String?
    public var replyToPreview: String?
    public var voiceDurationSec: Int
    public var waveform: [Float]
    public var reactions: [VCReactionItem]
    public var poll: VCPollPayload?
    public var event: VCEventPayload?
    public var location: VCLocationPayload?
    public var contactCard: VCContactPayload?
    public var fileName: String?
    public var fileSizeBytes: Int
    public var linkPreview: VCLinkPreview?
    public var deliveredAt: String?
    public var readAt: String?

    public init(
        id: Int = 0,
        clientUuid: String = "",
        conversationId: Int = 0,
        senderId: Int = 0,
        senderName: String = "",
        isMine: Bool = false,
        kind: VCMessageKind = .text,
        text: String = "",
        attachmentUrl: String? = nil,
        mediaUrls: [String] = [],
        createdAt: String = "",
        isRead: Bool = false,
        isDelivered: Bool = false,
        isFailed: Bool = false,
        isStarred: Bool = false,
        isPinned: Bool = false,
        isEdited: Bool = false,
        isDeletedForEveryone: Bool = false,
        isViewOnce: Bool = false,
        isViewOnceOpened: Bool = false,
        scheduledAt: String? = nil,
        replyToId: Int? = nil,
        replyToSender: String? = nil,
        replyToPreview: String? = nil,
        voiceDurationSec: Int = 0,
        waveform: [Float] = [],
        reactions: [VCReactionItem] = [],
        poll: VCPollPayload? = nil,
        event: VCEventPayload? = nil,
        location: VCLocationPayload? = nil,
        contactCard: VCContactPayload? = nil,
        fileName: String? = nil,
        fileSizeBytes: Int = 0,
        linkPreview: VCLinkPreview? = nil,
        deliveredAt: String? = nil,
        readAt: String? = nil
    ) {
        self.id = id
        self.clientUuid = clientUuid
        self.conversationId = conversationId
        self.senderId = senderId
        self.senderName = senderName
        self.isMine = isMine
        self.kind = kind
        self.text = text
        self.attachmentUrl = attachmentUrl
        self.mediaUrls = mediaUrls
        self.createdAt = createdAt
        self.isRead = isRead
        self.isDelivered = isDelivered
        self.isFailed = isFailed
        self.isStarred = isStarred
        self.isPinned = isPinned
        self.isEdited = isEdited
        self.isDeletedForEveryone = isDeletedForEveryone
        self.isViewOnce = isViewOnce
        self.isViewOnceOpened = isViewOnceOpened
        self.scheduledAt = scheduledAt
        self.replyToId = replyToId
        self.replyToSender = replyToSender
        self.replyToPreview = replyToPreview
        self.voiceDurationSec = voiceDurationSec
        self.waveform = waveform
        self.reactions = reactions
        self.poll = poll
        self.event = event
        self.location = location
        self.contactCard = contactCard
        self.fileName = fileName
        self.fileSizeBytes = fileSizeBytes
        self.linkPreview = linkPreview
        self.deliveredAt = deliveredAt
        self.readAt = readAt
    }
}

// MARK: - Conversation

public struct VCConversation: Codable, Equatable, Sendable, Identifiable {
    public var id: Int
    public var uuid: String
    public var title: String
    public var avatar: String?
    public var isGroup: Bool
    public var peerId: Int?
    public var peerPhone: String?
    public var isOnline: Bool
    public var isTyping: Bool
    public var lastMessage: String
    public var lastMessageAt: String
    public var unreadCount: Int
    public var isPinned: Bool
    public var isArchived: Bool
    public var isMuted: Bool
    public var isLocked: Bool
    public var isFavourite: Bool
    public var disappearingSeconds: Int
    public var pinnedMessageId: Int?

    public init(
        id: Int = 0,
        uuid: String = "",
        title: String = "",
        avatar: String? = nil,
        isGroup: Bool = false,
        peerId: Int? = nil,
        peerPhone: String? = nil,
        isOnline: Bool = false,
        isTyping: Bool = false,
        lastMessage: String = "",
        lastMessageAt: String = "",
        unreadCount: Int = 0,
        isPinned: Bool = false,
        isArchived: Bool = false,
        isMuted: Bool = false,
        isLocked: Bool = false,
        isFavourite: Bool = false,
        disappearingSeconds: Int = 0,
        pinnedMessageId: Int? = nil
    ) {
        self.id = id
        self.uuid = uuid
        self.title = title
        self.avatar = avatar
        self.isGroup = isGroup
        self.peerId = peerId
        self.peerPhone = peerPhone
        self.isOnline = isOnline
        self.isTyping = isTyping
        self.lastMessage = lastMessage
        self.lastMessageAt = lastMessageAt
        self.unreadCount = unreadCount
        self.isPinned = isPinned
        self.isArchived = isArchived
        self.isMuted = isMuted
        self.isLocked = isLocked
        self.isFavourite = isFavourite
        self.disappearingSeconds = disappearingSeconds
        self.pinnedMessageId = pinnedMessageId
    }
}

// MARK: - Status

public struct VCStatusSlide: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var userId: Int
    public var userName: String
    public var userAvatar: String?
    public var kind: String
    public var text: String
    public var mediaUrl: String?
    public var caption: String
    public var bgHex: String
    public var fontIndex: Int
    public var createdAt: String
    public var viewCount: Int
    public var isViewed: Bool
    public var myReaction: String?

    public init(
        id: String = "",
        userId: Int = 0,
        userName: String = "",
        userAvatar: String? = nil,
        kind: String = "text",
        text: String = "",
        mediaUrl: String? = nil,
        caption: String = "",
        bgHex: String = "",
        fontIndex: Int = 0,
        createdAt: String = "",
        viewCount: Int = 0,
        isViewed: Bool = false,
        myReaction: String? = nil
    ) {
        self.id = id
        self.userId = userId
        self.userName = userName
        self.userAvatar = userAvatar
        self.kind = kind
        self.text = text
        self.mediaUrl = mediaUrl
        self.caption = caption
        self.bgHex = bgHex
        self.fontIndex = fontIndex
        self.createdAt = createdAt
        self.viewCount = viewCount
        self.isViewed = isViewed
        self.myReaction = myReaction
    }
}

public struct VCStatusRing: Codable, Equatable, Sendable, Identifiable {
    public var id: Int { userId }
    public var userId: Int
    public var userName: String
    public var userAvatar: String?
    public var isMine: Bool
    public var isMuted: Bool
    public var slides: [VCStatusSlide]

    public var hasUnseen: Bool {
        slides.contains { !$0.isViewed }
    }

    public init(
        userId: Int = 0,
        userName: String = "",
        userAvatar: String? = nil,
        isMine: Bool = false,
        isMuted: Bool = false,
        slides: [VCStatusSlide] = []
    ) {
        self.userId = userId
        self.userName = userName
        self.userAvatar = userAvatar
        self.isMine = isMine
        self.isMuted = isMuted
        self.slides = slides
    }
}

public struct VCStatusViewerEntry: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var viewedAt: String
    public var reaction: String?

    public init(
        id: String = "",
        name: String = "",
        viewedAt: String = "",
        reaction: String? = nil
    ) {
        self.id = id
        self.name = name
        self.viewedAt = viewedAt
        self.reaction = reaction
    }
}

// MARK: - Calls

public struct VCCallLogItem: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var peerId: Int?
    public var conversationId: Int?
    public var peerName: String
    public var peerPhone: String?
    public var isVideo: Bool
    public var direction: String
    public var durationSec: Int
    public var createdAt: String

    public init(
        id: String = "",
        peerId: Int? = nil,
        conversationId: Int? = nil,
        peerName: String = "",
        peerPhone: String? = nil,
        isVideo: Bool = false,
        direction: String = "outgoing",
        durationSec: Int = 0,
        createdAt: String = ""
    ) {
        self.id = id
        self.peerId = peerId
        self.conversationId = conversationId
        self.peerName = peerName
        self.peerPhone = peerPhone
        self.isVideo = isVideo
        self.direction = direction
        self.durationSec = durationSec
        self.createdAt = createdAt
    }
}

public struct VCCallLink: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var code: String
    public var url: String
    public var isVideo: Bool
    public var createdAt: String

    public init(
        id: String = "",
        code: String = "",
        url: String = "",
        isVideo: Bool = true,
        createdAt: String = ""
    ) {
        self.id = id
        self.code = code
        self.url = url
        self.isVideo = isVideo
        self.createdAt = createdAt
    }
}

public struct VCCallSession: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var peerId: Int?
    public var conversationId: Int?
    public var peerName: String
    public var isVideo: Bool
    public var isIncoming: Bool
    public var phase: String
    public var connectedAt: Date?
    public var isCameraOn: Bool
    public var isFrontCamera: Bool
    public var isScreenSharing: Bool

    public init(
        id: String = "",
        peerId: Int? = nil,
        conversationId: Int? = nil,
        peerName: String = "",
        isVideo: Bool = true,
        isIncoming: Bool = false,
        phase: String = "",
        connectedAt: Date? = nil,
        isCameraOn: Bool = true,
        isFrontCamera: Bool = true,
        isScreenSharing: Bool = false
    ) {
        self.id = id
        self.peerId = peerId
        self.conversationId = conversationId
        self.peerName = peerName
        self.isVideo = isVideo
        self.isIncoming = isIncoming
        self.phase = phase
        self.connectedAt = connectedAt
        self.isCameraOn = isCameraOn
        self.isFrontCamera = isFrontCamera
        self.isScreenSharing = isScreenSharing
    }
}

public struct VCGroupCallParticipant: Codable, Equatable, Sendable, Identifiable {
    public var id: Int
    public var name: String
    public var isMuted: Bool
    public var isVideoOn: Bool
    public var isSpeaking: Bool
    public var isScreenSharing: Bool

    public init(
        id: Int = 0,
        name: String = "",
        isMuted: Bool = false,
        isVideoOn: Bool = false,
        isSpeaking: Bool = false,
        isScreenSharing: Bool = false
    ) {
        self.id = id
        self.name = name
        self.isMuted = isMuted
        self.isVideoOn = isVideoOn
        self.isSpeaking = isSpeaking
        self.isScreenSharing = isScreenSharing
    }
}

public struct VCGroupCallRoom: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var code: String
    public var title: String
    public var isVideo: Bool
    public var shareUrl: String
    public var participants: [VCGroupCallParticipant]
    public var startedAt: Date

    public init(
        id: String = "",
        code: String = "",
        title: String = "",
        isVideo: Bool = true,
        shareUrl: String = "",
        participants: [VCGroupCallParticipant] = [],
        startedAt: Date = Date()
    ) {
        self.id = id
        self.code = code
        self.title = title
        self.isVideo = isVideo
        self.shareUrl = shareUrl
        self.participants = participants
        self.startedAt = startedAt
    }
}

// MARK: - Channels & Communities

public struct VCChannelPost: Codable, Equatable, Sendable, Identifiable {
    public var id: Int
    public var text: String
    public var mediaUrl: String?
    public var createdAt: String
    public var reactions: [String: Int]
    public var myReaction: String?

    public init(
        id: Int = 0,
        text: String = "",
        mediaUrl: String? = nil,
        createdAt: String = "",
        reactions: [String: Int] = [:],
        myReaction: String? = nil
    ) {
        self.id = id
        self.text = text
        self.mediaUrl = mediaUrl
        self.createdAt = createdAt
        self.reactions = reactions
        self.myReaction = myReaction
    }
}

public struct VCChannel: Codable, Equatable, Sendable, Identifiable {
    public var id: Int
    public var name: String
    public var handle: String
    public var description: String
    public var followersCount: Int
    public var isFollowing: Bool
    public var isVerified: Bool
    public var isOwner: Bool
    public var posts: [VCChannelPost]

    public init(
        id: Int = 0,
        name: String = "",
        handle: String = "",
        description: String = "",
        followersCount: Int = 0,
        isFollowing: Bool = false,
        isVerified: Bool = false,
        isOwner: Bool = false,
        posts: [VCChannelPost] = []
    ) {
        self.id = id
        self.name = name
        self.handle = handle
        self.description = description
        self.followersCount = followersCount
        self.isFollowing = isFollowing
        self.isVerified = isVerified
        self.isOwner = isOwner
        self.posts = posts
    }
}

public struct VCCommunity: Codable, Equatable, Sendable, Identifiable {
    public var id: Int
    public var name: String
    public var description: String
    public var memberCount: Int
    public var linkedGroupIds: [Int]
    public var announcementGroupId: Int?

    public init(
        id: Int = 0,
        name: String = "",
        description: String = "",
        memberCount: Int = 0,
        linkedGroupIds: [Int] = [],
        announcementGroupId: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.memberCount = memberCount
        self.linkedGroupIds = linkedGroupIds
        self.announcementGroupId = announcementGroupId
    }
}

// MARK: - Linked Devices

public struct VCLinkedDevice: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var platform: String
    public var lastActiveAt: String
    public var isCurrent: Bool

    public init(
        id: String = "",
        name: String = "",
        platform: String = "",
        lastActiveAt: String = "",
        isCurrent: Bool = false
    ) {
        self.id = id
        self.name = name
        self.platform = platform
        self.lastActiveAt = lastActiveAt
        self.isCurrent = isCurrent
    }
}

// MARK: - Storage

public struct VCStorageChatUsage: Codable, Equatable, Sendable, Identifiable {
    public var id: Int { conversationId }
    public var conversationId: Int
    public var title: String
    public var isGroup: Bool
    public var messageCount: Int
    public var mediaBytes: Int

    public init(
        conversationId: Int = 0,
        title: String = "",
        isGroup: Bool = false,
        messageCount: Int = 0,
        mediaBytes: Int = 0
    ) {
        self.conversationId = conversationId
        self.title = title
        self.isGroup = isGroup
        self.messageCount = messageCount
        self.mediaBytes = mediaBytes
    }
}

// MARK: - Plus Subscription

public struct VCPlusPlan: Codable, Equatable, Sendable, Identifiable {
    public var id: String { code }
    public var code: String
    public var name: String
    public var priceUsd: Double
    public var priceAed: Int
    public var interval: String
    public var savingsBadge: String?
    public var features: [String]

    public init(
        code: String = "",
        name: String = "",
        priceUsd: Double = 0,
        priceAed: Int = 0,
        interval: String = "",
        savingsBadge: String? = nil,
        features: [String] = []
    ) {
        self.code = code
        self.name = name
        self.priceUsd = priceUsd
        self.priceAed = priceAed
        self.interval = interval
        self.savingsBadge = savingsBadge
        self.features = features
    }
}

public struct VCPlusPrivacy: Codable, Equatable, Sendable {
    public var hideBlueTicks: Bool
    public var hideOnline: Bool
    public var hideTyping: Bool
    public var antiDeleteVault: Bool
    public var appPinEnabled: Bool

    public init(
        hideBlueTicks: Bool = false,
        hideOnline: Bool = false,
        hideTyping: Bool = false,
        antiDeleteVault: Bool = false,
        appPinEnabled: Bool = false
    ) {
        self.hideBlueTicks = hideBlueTicks
        self.hideOnline = hideOnline
        self.hideTyping = hideTyping
        self.antiDeleteVault = antiDeleteVault
        self.appPinEnabled = appPinEnabled
    }

    public static let `default` = VCPlusPrivacy()
}

// MARK: - App Preferences

public struct VCAppPreferences: Codable, Equatable, Sendable {
    public var language: String
    public var enterIsSend: Bool
    public var fontSizeScale: Double
    public var wallpaperHex: String
    public var autoReplyEnabled: Bool
    public var autoReplyText: String
    public var messageTone: String
    public var callRingtone: String
    public var vibrateEnabled: Bool
    public var showNotificationPreview: Bool
    public var autoDownloadWifi: Bool
    public var autoDownloadCellular: Bool
    public var autoDownloadRoaming: Bool
    public var statusPrivacyMode: String
    public var twoStepPinEnabled: Bool
    public var lastBackupAt: String?
    public var faceIdAppLockEnabled: Bool?
    public var lowDataCallMode: Bool?
    public var autoBackupSchedule: String?
    public var lockedChatsSecretCode: String?
    public var hideLockedChatsFolder: Bool?
    public var passkeyRegistered: Bool?
    public var defaultHdMedia: Bool?
    public var silenceUnknownCallers: Bool?
    public var protectIpInCalls: Bool?
    public var usernameHandle: String?
    public var usernamePin: String?

    public init(
        language: String = "en",
        enterIsSend: Bool = false,
        fontSizeScale: Double = 1.0,
        wallpaperHex: String = "",
        autoReplyEnabled: Bool = false,
        autoReplyText: String = "",
        messageTone: String = "classic",
        callRingtone: String = "classic",
        vibrateEnabled: Bool = true,
        showNotificationPreview: Bool = true,
        autoDownloadWifi: Bool = true,
        autoDownloadCellular: Bool = false,
        autoDownloadRoaming: Bool = false,
        statusPrivacyMode: String = "contacts",
        twoStepPinEnabled: Bool = false,
        lastBackupAt: String? = nil,
        faceIdAppLockEnabled: Bool? = nil,
        lowDataCallMode: Bool? = nil,
        autoBackupSchedule: String? = nil,
        lockedChatsSecretCode: String? = nil,
        hideLockedChatsFolder: Bool? = nil,
        passkeyRegistered: Bool? = nil,
        defaultHdMedia: Bool? = nil,
        silenceUnknownCallers: Bool? = nil,
        protectIpInCalls: Bool? = nil,
        usernameHandle: String? = nil,
        usernamePin: String? = nil
    ) {
        self.language = language
        self.enterIsSend = enterIsSend
        self.fontSizeScale = fontSizeScale
        self.wallpaperHex = wallpaperHex
        self.autoReplyEnabled = autoReplyEnabled
        self.autoReplyText = autoReplyText
        self.messageTone = messageTone
        self.callRingtone = callRingtone
        self.vibrateEnabled = vibrateEnabled
        self.showNotificationPreview = showNotificationPreview
        self.autoDownloadWifi = autoDownloadWifi
        self.autoDownloadCellular = autoDownloadCellular
        self.autoDownloadRoaming = autoDownloadRoaming
        self.statusPrivacyMode = statusPrivacyMode
        self.twoStepPinEnabled = twoStepPinEnabled
        self.lastBackupAt = lastBackupAt
        self.faceIdAppLockEnabled = faceIdAppLockEnabled
        self.lowDataCallMode = lowDataCallMode
        self.autoBackupSchedule = autoBackupSchedule
        self.lockedChatsSecretCode = lockedChatsSecretCode
        self.hideLockedChatsFolder = hideLockedChatsFolder
        self.passkeyRegistered = passkeyRegistered
        self.defaultHdMedia = defaultHdMedia
        self.silenceUnknownCallers = silenceUnknownCallers
        self.protectIpInCalls = protectIpInCalls
        self.usernameHandle = usernameHandle
        self.usernamePin = usernamePin
    }

    public static let `default` = VCAppPreferences()
}