import SwiftUI
import Combine
import Contacts
import CryptoKit
import AuthenticationServices
import SafariServices
import StoreKit
import UIKit

// OWNER READ-ONLY PLANS LOCK (2026-11-16): All Creator Plans & Monthly Cloud Quotas in the iOS Partner Hub app run in 100% Read-Only Overview Mode ("read only all plan banao").
let appleIapSdkEnabled = false

/// Primary iOS destinations for `Lipslay Partner Hub` (`Discover`, `Reels`, `Chats`, `Studio`, `Partner Tiers`, `Wallet`).
enum PartnerHubTab: Int, CaseIterable, Identifiable {
    case marketplace = 0
    case reels = 1
    case chats = 2
    case studio = 3
    case loyaltyVault = 4
    case wallet = 5

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .marketplace: return "Discover"
        case .reels: return "Reels"
        case .chats: return "Chats"
        case .studio: return "Studio"
        case .loyaltyVault: return "Partner Tiers"
        case .wallet: return "Wallet"
        }
    }

    var systemImage: String {
        switch self {
        case .marketplace: return "flame.fill"
        case .reels: return "play.square.stack.fill"
        case .chats: return "bubble.left.and.bubble.right.fill"
        case .studio: return "sparkles"
        case .loyaltyVault: return "crown.fill"
        case .wallet: return "wallet.pass.fill"
        }
    }
}

/// Scrollable Studio mode selector inside `PartnerStudioTabView` (`Quick Lead` | `Multi-Live` | `Comment-DM` | `Auto-Post` | `Campaigns` | `Toolkit` | `Academy` | `Link Studio` | `Expert` | `Brands`).
enum PartnerStudioSegment: String, CaseIterable, Identifiable {
    case quickLead = "Quick Lead"
    case multiLive = "Multi-Live"
    case commentDm = "Comment-DM"
    case autoPost = "Auto-Post"
    case postAndEarn = "Campaigns"
    case toolkit = "Toolkit"
    case academy = "Academy"
    case linkStudio = "Link Studio"
    case expertBoost = "Expert"
    case myBrands = "Brands"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .quickLead: return "bolt.heart.fill"
        case .multiLive: return "dot.radiowaves.left.and.right"
        case .commentDm: return "bubble.left.and.exclamationmark.bubble.right.fill"
        case .autoPost: return "bolt.badge.automatic.fill"
        case .postAndEarn: return "play.rectangle.on.rectangle.fill"
        case .toolkit: return "briefcase.fill"
        case .academy: return "graduationcap.fill"
        case .linkStudio: return "link.badge.plus"
        case .expertBoost: return "person.crop.circle.badge.checkmark"
        case .myBrands: return "globe.badge.chevron.backward"
        }
    }
}

typealias MainTabViewModel = PartnerHubViewModel

/// Centralized `@MainActor` state coordinator for `Lipslay Partner Hub` & Universal Messenger.
@MainActor
final class PartnerHubViewModel: ObservableObject {
    // MARK: - Local Cache Keys (`UserDefaults`)

    private enum CacheKey {
        static let prefix = "lipslay.partnerhub."
        static let marketplaceCatalog = "lipslay.partnerhub.cached_marketplace.v2"
        static let creatorCampaigns = "lipslay.partnerhub.cached_creator_campaigns.v1"
        static let savedLinks = "lipslay.partnerhub.saved_links.v2"
        static let savedIban = "lipslay.partnerhub.saved_iban.v2"
        static let savedAccountHolder = "lipslay.partnerhub.saved_holder.v2"
        static let savedBankName = "lipslay.partnerhub.saved_bank_name.v1"
        static let displayCurrency = "lipslay.partnerhub.display_currency.v2"
        static let academyLanguage = "lipslay.partnerhub.academy_lang.v1"
        static let completedLessons = "lipslay.partnerhub.completed_lessons.v1"
        static let certifiedCreator = "lipslay.partnerhub.certified_creator.v1"
        static let quickLeads = "lipslay.partnerhub.quick_leads.v1"
        static let commentDmRules = "lipslay.partnerhub.comment_dm_rules.v1"
        static let liveStudioConfig = "lipslay.partnerhub.live_studio_config.v1"
        static let analyticsCache = "lipslay.partnerhub.analytics_cache.v1"
        static let subscriptionStatus = "lipslay.partnerhub.subscription_status.v1"
        static let smartContacts = "lipslay.partnerhub.smart_contacts.v1"
        static let vaultedConversationIds = "lipslay.partnerhub.vaulted_conv_ids.v1"
        static let vaultPinHash = "lipslay.partnerhub.vault_pin_hash.v1"
        static let scheduledMessages = "lipslay.partnerhub.scheduled_messages.v1"

        static let allUserScopedKeys: [String] = [
            marketplaceCatalog,
            creatorCampaigns,
            savedLinks,
            savedIban,
            savedAccountHolder,
            savedBankName,
            displayCurrency,
            academyLanguage,
            completedLessons,
            certifiedCreator,
            quickLeads,
            commentDmRules,
            liveStudioConfig,
            analyticsCache,
            subscriptionStatus,
            smartContacts,
            vaultedConversationIds,
            vaultPinHash,
            scheduledMessages
        ]
    }

    // MARK: - Navigation & Session State

    @Published var selectedTab: PartnerHubTab = .marketplace {
        willSet {
            if newValue == .loyaltyVault && selectedTab != .loyaltyVault {
                previousTab = selectedTab
            }
        }
    }
    @Published var previousTab: PartnerHubTab = .wallet
    @Published var selectedStudioSegment: PartnerStudioSegment = .quickLead
    @Published var isStudioShowingSubTool: Bool = false
    @Published var showQuickCreateSheet: Bool = false
    @Published var showQuickLeadSheet: Bool = false
    @Published var showCloudPlansSheet: Bool = false
    @Published var showQuotaNoticeAlert: Bool = false
    @Published var showContextualHelpSheet: Bool = false
    @Published var contextualHelpTopic: String = "marketplace"
    @Published private(set) var isAuthenticated: Bool = false
    @Published private(set) var currentUser: PartnerUserProfile?
    @Published var showAuthSheet: Bool = false
    @Published var isAuthenticating: Bool = false
    @Published var authErrorMessage: String?

    // MARK: - Luxury Creator Identity & Sparkline Helpers

    var isCertifiedCreator: Bool {
        guard isAuthenticated else { return false }
        let kyc = (currentUser?.kycStatus ?? walletSummary.kycStatus).lowercased()
        return academyData.isCertifiedCreator
            || kyc == "verified"
            || kyc == "approved"
            || walletSummary.loyaltyVault.confirmedConversions > 0
    }

    var resolvedCreatorHandle: String {
        guard isAuthenticated else {
            return "@creator"
        }
        let bioHandle = bioProfile.handle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !bioHandle.isEmpty {
            return bioHandle.hasPrefix("@") ? bioHandle : "@\(bioHandle)"
        }
        if let connected = socialAccounts.first(where: { $0.isConnected && !$0.handle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            let h = connected.handle.trimmingCharacters(in: .whitespacesAndNewlines)
            return h.hasPrefix("@") ? h : "@\(h)"
        }
        if let user = currentUser {
            let clean = user.name
                .lowercased()
                .replacingOccurrences(of: " ", with: ".")
                .filter { $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" }
            if !clean.isEmpty && clean != "lipslay.partner" {
                return "@\(clean)"
            }
        }
        return "@lipslay.creator"
    }

    var resolvedCreatorDisplayName: String {
        if let user = currentUser, isAuthenticated {
            let trimmed = user.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        if isAuthenticated {
            let bioName = bioProfile.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !bioName.isEmpty {
                return bioName
            }
            return "Lipslay Creator"
        }
        return "Guest Creator"
    }

    var resolvedPrimaryPromoCode: String {
        if let code = namedPromoCodes.first?.code, !code.isEmpty {
            return code.uppercased()
        }
        if let userCode = PartnerURLNormalizer.cleanNonNullString(currentUser?.partnerCode) {
            return userCode.uppercased()
        }
        if let walletCode = PartnerURLNormalizer.cleanNonNullString(walletSummary.affiliateCode) {
            return walletCode.uppercased()
        }
        return "CREATOR10"
    }

    static func preSaveBioHandleFallback(for user: PartnerUserProfile?) -> String {
        guard let user, user.id > 0 else { return "creator" }
        let rawName = user.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var slugChars: [Character] = []
        var prevDot = false
        for ch in rawName {
            if ch.isASCII && (ch.isLetter || ch.isNumber) {
                slugChars.append(ch)
                prevDot = false
            } else if !prevDot && !slugChars.isEmpty {
                slugChars.append(".")
                prevDot = true
            }
        }
        while slugChars.last == "." {
            slugChars.removeLast()
        }
        var baseSlug = String(slugChars)
        if baseSlug.count < 3 || baseSlug == "lipslay.partner" {
            baseSlug = "creator"
        }
        let capped = String(baseSlug.prefix(42))
        return "\(capped).\(user.id)"
    }

    var publicBioShopUrl: String {
        resolvedBioShopUrl
    }

    var resolvedBioShopUrl: String {
        if let validPublic = PartnerURLNormalizer.cleanNonNullString(bioProfile.publicUrl) {
            let sanitized = PartnerHubApiClient.sanitizePublicUrl(validPublic)
            #if DEBUG
            if sanitized.lowercased().hasPrefix("https://") || sanitized.lowercased().hasPrefix("http://") {
                return sanitized
            }
            #else
            if sanitized.lowercased().hasPrefix("https://") {
                return sanitized
            }
            #endif
        }
        let savedHandle = bioProfile.handle
            .replacingOccurrences(of: "@", with: "")
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if !savedHandle.isEmpty {
            return "\(PartnerURLNormalizer.defaultOrigin)/partner-hub/u/\(savedHandle)"
        }
        let fallbackHandle = Self.preSaveBioHandleFallback(for: isAuthenticated ? currentUser : nil)
        return "\(PartnerURLNormalizer.defaultOrigin)/partner-hub/u/\(fallbackHandle)"
    }

    @discardableResult
    func requireAuthForCreatorShare(
        _ prompt: String = "Sign in or create a free Partner account to share your tracked creator link!"
    ) -> Bool {
        guard isAuthenticated else {
            PartnerHaptics.lightImpact()
            showAuthSheet = true
            showBanner(prompt, isError: false)
            return false
        }
        return true
    }

    func shareOfferOnWhatsApp(_ offer: MarketplaceOffer) {
        guard requireAuthForCreatorShare("Sign in free first so your WhatsApp link tracks commissions to your wallet!") else {
            return
        }
        let shareText = offer.formattedReelKitText(
            language: .en,
            partnerCode: currentUser?.partnerCode
        )
        launchSocialAppDeepLink(for: .whatsapp, shareText: shareText)
    }

    func copyOfferTrackedLink(_ offer: MarketplaceOffer) {
        guard requireAuthForCreatorShare("Sign in free first to copy your personal tracked link!") else {
            return
        }
        let trackedUrl = offer.effectiveShareUrl(partnerCode: currentUser?.partnerCode)
        UIPasteboard.general.string = trackedUrl
        showBanner("Tracked link copied: \(trackedUrl)")
    }

    func copyBioShopLinkToClipboard(customConfirmation: String? = nil) {
        guard requireAuthForCreatorShare("Sign in free to claim & copy your @handle Bio-Shop URL!") else {
            return
        }
        let url = resolvedBioShopUrl
        UIPasteboard.general.string = url
        showBanner(customConfirmation ?? "Bio-Shop URL copied: \(url)")
    }

    var connectedPlatformsBadgeText: String {
        let connected = socialAccounts.filter(\.isConnected)
        if connected.isEmpty {
            return "No channels linked yet"
        }
        let labels = connected.prefix(4).map { acc -> String in
            switch acc.platform.lowercased() {
            case "tiktok": return "TT"
            case "instagram": return "IG"
            case "youtube": return "YT"
            case "facebook": return "FB"
            default: return acc.platform.prefix(2).uppercased()
            }
        }
        return labels.joined(separator: " · ")
    }

    var sevenDayAttributionSeries: [Double] {
        let recentAmounts = analytics.recentConversions.prefix(7).map(\.affiliateAmountAed).reversed()
        if recentAmounts.count >= 2 {
            var running = 0.0
            return recentAmounts.map { amt in
                running += max(0.0, amt)
                return running
            }
        }
        let base = max(walletSummary.availableBalanceAed + walletSummary.escrowBalanceAed, marketplaceSummary.availableBalanceAed)
        if base > 0 {
            return [0, 0, 0, 0, 0, 0, base]
        }
        return [0, 0, 0, 0, 0, 0, 0]
    }

    func openStudioTool(_ segment: PartnerStudioSegment) {
        PartnerHaptics.lightImpact()
        selectedStudioSegment = segment
        isStudioShowingSubTool = true
        selectedTab = .studio
    }

    func returnToStudioHub() {
        PartnerHaptics.lightImpact()
        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            isStudioShowingSubTool = false
        }
    }

    // MARK: - Toast / Status Banner

    @Published var bannerMessage: String?
    @Published var bannerIsError: Bool = false

    // MARK: - 1. Marketplace State

    @Published var marketplaceSummary: MarketplaceSummary = MarketplaceSummary()
    @Published var selectedPartnerCategory: PartnerCategory = .all
    @Published var marketplaceSort: MarketplaceSortOption = .recommended
    @Published var searchQuery: String = ""
    @Published var offers: [MarketplaceOffer] = []
    @Published var isLoadingMarketplace: Bool = false
    @Published var isOfflineCachedMode: Bool = false
    @Published var marketplaceErrorMessage: String?

    // MARK: - 2. Universal Messenger & Calling State

    @Published var conversations: [MessengerConversation] = []
    @Published var isLoadingConversations: Bool = false
    @Published var isOpeningDirectChat: Bool = false
    @Published var messengerFilter: String = "All"
    @Published var messengerSearchQuery: String = ""
    @Published var messengerPath: [MessengerConversation] = []
    @Published var messagesByConversation: [String: [MessengerMessage]] = [:]
    @Published private(set) var typingConversationIds: Set<String> = []

    // Phase 4 Core-Chat Parity State
    @Published var messengerStatusUsers: [PartnerMessengerStatusUser] = []
    @Published var isLoadingStatusFeed: Bool = false
    @Published var isPublishingStatus: Bool = false
    @Published var isCreatingGroupOrBroadcast: Bool = false
    @Published var starredMessages: [MessengerMessage] = []
    @Published var isLoadingStarredMessages: Bool = false
    @Published var callHistory: [PartnerCallLogItem] = []
    @Published var isLoadingCallHistory: Bool = false
    @Published var vaultedConversationIds: Set<String> = []
    @Published var isVaultUnlocked: Bool = false
    @Published var scheduledMessages: [PartnerScheduledMessageItem] = []
    @Published var vipLoyaltyStatus: PartnerVipLoyaltyStatus = PartnerVipLoyaltyStatus()
    @Published var isLoadingVipLoyaltyStatus: Bool = false

    static let messengerFilters: [String] = [
        "All",
        "Unread",
        "Experts & Brands",
        "Groups",
        "Support"
    ]

    var hasVaultPin: Bool {
        !(defaults.string(forKey: CacheKey.vaultPinHash) ?? "").isEmpty
    }

    var vaultedConversations: [MessengerConversation] {
        conversations.filter { vaultedConversationIds.contains($0.id) }
    }

    var totalUnreadChats: Int {
        conversations
            .filter { !vaultedConversationIds.contains($0.id) }
            .reduce(0) { $0 + max(0, $1.unreadCount) }
    }

    // MARK: - 3. Link Studio & Funnel Analytics State

    @Published var selectedOfferId: String = ""
    @Published var selectedProjectSlug: String = "lipslay-beauty-spa"
    @Published var subIdInput: String = "ig_reel"
    @Published var customPromoCodeInput: String = ""
    @Published var latestGeneratedLink: GeneratedPartnerLink?
    @Published var analyticsPeriod: AnalyticsPeriod = .thirtyDays
    @Published var analytics: PartnerAnalyticsResponse = PartnerAnalyticsResponse()
    @Published var savedLinksHistory: [GeneratedPartnerLink] = []
    @Published var isGeneratingLink: Bool = false
    @Published var isLoadingAnalytics: Bool = false

    // MARK: - 3B. Creator Campaign Studio (`Campaigns`) State

    @Published var creatorCampaigns: [CreatorCampaign] = []
    @Published var creatorPostSummary: CreatorPostSummary = CreatorPostSummary()
    @Published var creatorPosts: [CreatorPost] = []
    @Published var isLoadingCreatorCampaigns: Bool = false
    @Published var isLoadingCreatorPosts: Bool = false
    @Published var isSubmittingCreatorPost: Bool = false
    @Published var selectedCreatorCampaignId: String = ""
    @Published var selectedCreatorOfferId: String = ""
    @Published var postPlatformInput: CreatorSocialPlatform = .tiktok
    @Published var postUrlInput: String = ""
    @Published var postCaptionInput: String = ""

    // MARK: - 3C. 1-Click Social Linking & Auto-Post State (`SocialAutoPostView`)

    @Published var socialAccounts: [ConnectedSocialAccount] = []
    @Published var autoPostQueue: [AutoPostQueueItem] = []
    @Published var winningRadar: [WinningProductRadarItem] = []
    @Published var latestInstantAutoPost: AutoPostQueueItem?
    @Published var instantSelectedOfferRef: String = "proj:lipslay-beauty-spa"
    @Published var instantSelectedPlatform: AutoPostPlatform = .tiktok
    @Published var instantSelectedLanguage: CreatorContentLanguage = .en
    @Published var isLoadingSocialAutoPost: Bool = false
    @Published var isGeneratingInstantPost: Bool = false
    @Published var isConnectingSocialPlatform: String?

    // MARK: - 3D. 12-Tool Creator Marketing Arsenal State (`Toolkit`)

    @Published var bioProfile: BioShopProfile = BioShopProfile()
    @Published var toolkitStandeeInfo: CreatorQrStandeeInfo = CreatorQrStandeeInfo()
    @Published var namedPromoCodes: [NamedPromoCodeItem] = []
    @Published var aiGeneratedScripts: [AiViralScriptResult] = []
    @Published var arsenalTools: [CreatorArsenalToolItem] = []
    @Published var isLoadingToolkit: Bool = false
    @Published var isSavingBioProfile: Bool = false
    @Published var isCreatingPromoCode: Bool = false
    @Published var isGeneratingAiScript: Bool = false

    // MARK: - 3E. 5-Layer Creator Academy & 24/7 AI Coach State (`Academy`)

    @Published var academyLanguage: CreatorContentLanguage = .en
    @Published var academyData: CreatorAcademyResponse = CreatorAcademyResponse()
    @Published var aiCoachMessages: [AiCoachChatTurn] = []
    @Published var isLoadingAcademy: Bool = false
    @Published var isSavingAcademyProgress: Bool = false
    @Published var isAskingAiCoach: Bool = false

    // MARK: - 3F. ⚡ 10-Second Quick Lead Sales State (`QuickLeadSalesView`)

    @Published var quickLeadSummary: QuickLeadSummary = QuickLeadSummary()
    @Published var quickLeads: [QuickLeadItem] = []
    @Published var preselectedQuickLeadOfferRef: String = ""
    @Published var isLoadingQuickLeads: Bool = false
    @Published var isSubmittingQuickLead: Bool = false

    // MARK: - 3G. 💬 Viral Comment-to-DM Engine State (`MultiLiveAndCommentDmView`)

    @Published var commentDmRules: [CommentDmRule] = []
    @Published var commentDmMatchedTotal: Int = 0
    @Published var commentDmSentTotal: Int = 0
    @Published var commentDmAutoLeadsTotal: Int = 0
    @Published var latestCommentDmSimulation: SimulateCommentDmResponse?
    @Published var isLoadingCommentDm: Bool = false
    @Published var isSavingCommentDmRule: Bool = false
    @Published var isSimulatingCommentDm: Bool = false

    // MARK: - 3H. 📡 Multi-Live Restreaming & Live Shopping Studio State

    @Published var liveDestinations: [LiveStreamDestination] = []
    @Published var myLiveSessions: [LiveShoppingSession] = []
    @Published var liveActiveStreams: [LiveShoppingSession] = []
    @Published var activeLiveSession: LiveShoppingSession = LiveShoppingSession()
    @Published var isLoadingLiveStudio: Bool = false
    @Published var isUpdatingLiveStudio: Bool = false

    // MARK: - 4. Expert Boost State

    @Published var expertBoost: ExpertBoostState = ExpertBoostState(isEnabled: false, commissionPct: 10.0)
    @Published var isLoadingExpertBoost: Bool = false
    @Published var isSavingExpertBoost: Bool = false

    // MARK: - 5. Loyalty Vault & Unified Wallet State

    @Published var walletSummary: WalletSummaryResponse = WalletSummaryResponse()
    @Published var selectedDisplayCurrency: PartnerDisplayCurrency = .aed
    @Published var isLoadingWallet: Bool = false
    @Published var isSubmittingWithdrawal: Bool = false
    @Published var isDeletingAccount: Bool = false

    // MARK: - 6. Cloud Creator Toolkit Subscription & StoreKit 2 State

    @Published var subscriptionStatus: SubscriptionStatusResponse = SubscriptionStatusResponse()
    @Published var selectedBillingInterval: CreatorBillingInterval = .monthly
    @Published var quotaExceededAlertMessage: String?
    @Published var storeKitProductsById: [String: Product] = [:]
    @Published var isLoadingSubscription: Bool = false
    @Published var isProcessingSubscription: Bool = false
    @Published var activeProcessingPlanCode: String?

    // MARK: - 7. Affiliate Smart Contacts & Referral Sync State

    @Published var smartContactsState: AffiliateSmartContactsState = AffiliateSmartContactsState()
    @Published var showSmartContactsSheet: Bool = false
    @Published var smartContactsInitialTab: Int = 0
    @Published var prefilledQuickLeadContact: AffiliateQuickLeadPrefill?
    @Published var hasEvaluatedMessengerContactsAutoPrompt: Bool = false
    @Published var blockedLiveSenderNames: Set<String> = Set(
        UserDefaults.standard.stringArray(forKey: "lipslay.partnerhub.blocked_live_senders.v1") ?? []
    )

    private let api: PartnerHubApiClient
    private let contactSyncService: AffiliateContactSyncService
    private let keychain: KeychainService
    private let defaults: UserDefaults
    private var bannerDismissTask: Task<Void, Never>?
    private var lastAutoContactsSyncDate: Date?
    nonisolated(unsafe) private var contactStoreObserver: NSObjectProtocol?
    nonisolated(unsafe) private var contactStoreDebounceTask: Task<Void, Never>?
    nonisolated(unsafe) private var soketiObserver: NSObjectProtocol?
    nonisolated(unsafe) private var scheduledDispatcherTask: Task<Void, Never>?
    nonisolated(unsafe) private var typingExpiryTasks: [String: Task<Void, Never>] = [:]

    deinit {
        contactStoreDebounceTask?.cancel()
        scheduledDispatcherTask?.cancel()
        for task in typingExpiryTasks.values {
            task.cancel()
        }
        if let observer = contactStoreObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let soketiObserver {
            NotificationCenter.default.removeObserver(soketiObserver)
        }
    }

    init(
        api: PartnerHubApiClient = .shared,
        contactSyncService: AffiliateContactSyncService = .shared,
        keychain: KeychainService = .shared,
        defaults: UserDefaults = .standard
    ) {
        self.api = api
        self.contactSyncService = contactSyncService
        self.keychain = keychain
        self.defaults = defaults

        if let token = keychain.readToken(), !token.isEmpty {
            self.isAuthenticated = true
            self.currentUser = keychain.readProfile() ?? PartnerUserProfile()
        } else {
            self.isAuthenticated = false
            self.currentUser = nil
        }

        if let rawCurrency = defaults.string(forKey: CacheKey.displayCurrency),
           let parsedCurrency = PartnerDisplayCurrency(rawValue: rawCurrency.uppercased()) {
            self.selectedDisplayCurrency = parsedCurrency
        }

        if let cachedMarketplace = Self.readCachedMarketplace(from: defaults), !cachedMarketplace.offers.isEmpty {
            self.marketplaceSummary = cachedMarketplace.summary
            self.offers = MarketplaceOffer.deduplicate(cachedMarketplace.offers)
        } else {
            self.offers = MarketplaceOffer.deduplicate(Self.curatedStarterCatalog)
        }

        if let cachedCampaigns = Self.readCachedCreatorCampaigns(from: defaults), !cachedCampaigns.isEmpty {
            self.creatorCampaigns = CreatorCampaign.deduplicate(cachedCampaigns)
        } else {
            self.creatorCampaigns = CreatorCampaign.deduplicate(Self.curatedCreatorCampaigns)
        }
        if let firstCamp = self.creatorCampaigns.first {
            self.selectedCreatorCampaignId = firstCamp.id
            self.selectedCreatorOfferId = firstCamp.offerId
            self.postCaptionInput = "\(firstCamp.requiredTag) \(firstCamp.requiredHashtags)"
        }

        self.savedLinksHistory = Self.readSavedLinks(from: defaults)
        if let firstSaved = self.savedLinksHistory.first {
            self.latestGeneratedLink = firstSaved
        }

        var initialWallet = WalletSummaryResponse()
        if let cachedIban = PartnerURLNormalizer.cleanNonNullString(defaults.string(forKey: CacheKey.savedIban)) {
            initialWallet.savedIban = cachedIban
        }
        if let cachedHolder = PartnerURLNormalizer.cleanNonNullString(defaults.string(forKey: CacheKey.savedAccountHolder)) {
            initialWallet.savedAccountHolder = cachedHolder
        }
        if let cachedBank = PartnerURLNormalizer.cleanNonNullString(defaults.string(forKey: CacheKey.savedBankName)) {
            initialWallet.savedBankName = cachedBank
        }
        self.walletSummary = initialWallet

        if let cachedSub = Self.readCachedSubscriptionStatus(from: defaults) {
            self.subscriptionStatus = cachedSub
        }

        self.smartContactsState = AffiliateContactSyncService.readCachedState(from: defaults)

        self.socialAccounts = Self.defaultSocialAccounts()
        self.winningRadar = Self.curatedWinningRadar
        self.arsenalTools = Self.curatedArsenalTools
        self.commentDmRules = []
        self.liveDestinations = Self.defaultLiveDestinations()
        self.myLiveSessions = []
        self.activeLiveSession = Self.defaultLiveSession(partnerCode: self.currentUser?.partnerCode)

        if let savedLangRaw = defaults.string(forKey: CacheKey.academyLanguage) {
            self.academyLanguage = CreatorContentLanguage.from(savedLangRaw)
        }
        let savedLessons = defaults.stringArray(forKey: CacheKey.completedLessons) ?? []
        let savedCert = defaults.bool(forKey: CacheKey.certifiedCreator)
        self.academyData = Self.curatedAcademyContent(
            for: self.academyLanguage,
            completedLessonIds: savedLessons,
            isCertified: savedCert,
            hasConnectedSocial: false,
            hasBioHandle: false
        )
        self.aiCoachMessages = [
            AiCoachChatTurn(
                isUser: false,
                message: Self.welcomeCoachPrompt(for: self.academyLanguage),
                suggestedPrompts: Self.defaultCoachSuggestions(for: self.academyLanguage)
            )
        ]

        startContactStoreChangeObserverIfAuthorized()
        self.vaultedConversationIds = Set(defaults.stringArray(forKey: CacheKey.vaultedConversationIds) ?? [])
        self.scheduledMessages = Self.readScheduledMessages(from: defaults)
        if self.isAuthenticated,
           let cachedMessenger = Self.readMessengerDiskCache(expectedUserId: self.currentUser?.id) {
            self.conversations = cachedMessenger.conversations
            self.messagesByConversation = cachedMessenger.messagesByConversation
        }
        startScheduledMessagesAutoDispatcher()
        startSoketiEventObserver()
    }

    // MARK: - Lifecycle Bootstrap

    func refreshAllData() async {
        async let marketplaceTask: Void = loadMarketplace()
        async let reelsTask: Void = loadAffiliateReelsFeed()
        async let campaignsTask: Void = loadCreatorCampaigns()
        async let academyTask: Void = loadCreatorAcademy()
        async let storeKitTask: Void = loadStoreKitProducts()
        async let subscriptionTask: Void = loadSubscriptionStatus()
        _ = await (marketplaceTask, reelsTask, campaignsTask, academyTask, storeKitTask, subscriptionTask)

        if isAuthenticated {
            async let chatsTask: Void = loadConversations()
            async let statusFeedTask: Void = loadMessengerStatusFeed()
            async let vipStatusTask: Void = loadVipLoyaltyStatus()
            async let analyticsTask: Void = loadAnalytics()
            async let creatorPostsTask: Void = loadCreatorPosts()
            async let socialAutoTask: Void = loadSocialAutoPost()
            async let toolkitTask: Void = loadCreatorToolkit()
            async let quickLeadsTask: Void = loadQuickLeads()
            async let commentDmTask: Void = loadCommentDm()
            async let liveStudioTask: Void = loadLiveStudio()
            async let boostTask: Void = loadExpertBoost()
            async let walletTask: Void = loadWalletSummary()
            async let contactsAutoTask: Void = handleAppForegroundContactsHeartbeatAndSync()
            _ = await (
                chatsTask,
                statusFeedTask,
                vipStatusTask,
                analyticsTask,
                creatorPostsTask,
                socialAutoTask,
                toolkitTask,
                quickLeadsTask,
                commentDmTask,
                liveStudioTask,
                boostTask,
                walletTask,
                contactsAutoTask
            )
        } else {
            await handleAppForegroundContactsHeartbeatAndSync()
        }
    }

    func handleIncomingURL(_ url: URL) {
        let fullLower = url.absoluteString.lowercased()
        let hostOrPath = "\((url.host ?? "").lowercased())/\(url.path.lowercased())"
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryItems = components?.queryItems ?? []

        // Handle plan status sync callback (`lipslaypartner://subscription-callback`)
        if hostOrPath.contains("stripe-callback") || hostOrPath.contains("subscription-callback") {
            Task {
                await refreshSubscriptionStatus()
                await loadWalletSummary()
            }
            return
        }

        // Handle OAuth redirect callback (`lipslaypartner://oauth-callback?token=...` or social linking)
        if hostOrPath.contains("oauth") || hostOrPath.contains("social-connect") || queryItems.contains(where: { $0.name == "oauth_status" || $0.name == "platform" || $0.name == "token" || $0.name == "access_token" || $0.name == "auth_token" }) {
            if let authToken = ["token", "access_token", "sanctum_token", "plainTextToken", "auth_token"]
                .compactMap({ key in queryItems.first(where: { $0.name.lowercased() == key.lowercased() })?.value })
                .first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                Task {
                    _ = await completeOAuthTokenSignIn(token: authToken, queryItems: queryItems)
                }
                return
            }

            let statusParam = queryItems.first(where: { $0.name == "status" || $0.name == "oauth_status" })?.value?.lowercased() ?? "ok"
            let errorMsg = queryItems.first(where: { $0.name == "error_description" || $0.name == "message" || $0.name == "error" })?.value
            let platformRaw = queryItems.first(where: { $0.name == "platform" || $0.name == "provider" })?.value ?? "tiktok"
            let handleRaw = queryItems.first(where: { $0.name == "handle" || $0.name == "username" })?.value ?? ""
            selectedStudioSegment = .autoPost
            isStudioShowingSubTool = true
            selectedTab = .studio
            let platformLabel = AutoPostPlatform.from(platformRaw).shortName
            if statusParam == "error" || statusParam == "failed" || statusParam == "cancelled" {
                showBanner(errorMsg ?? "\(platformLabel) authorization was cancelled or declined.", isError: true)
            } else {
                showBanner(handleRaw.isEmpty ? "\(platformLabel) linked! Updating Auto-Pilot settings…" : "\(platformLabel) (\(handleRaw)) linked successfully!")
            }
            Task {
                async let autoPostTask: Void = loadSocialAutoPost()
                async let toolkitTask: Void = loadCreatorToolkit()
                _ = await (autoPostTask, toolkitTask)
            }
            return
        }

        if let ref = queryItems.first(where: { $0.name == "offer" || $0.name == "offer_ref" })?.value {
            selectedOfferId = ref
            instantSelectedOfferRef = ref
            openStudioTool(fullLower.contains("autopost") ? .autoPost : .linkStudio)
        } else if hostOrPath.contains("quick-lead") || hostOrPath.contains("quicklead") {
            openStudioTool(.quickLead)
        } else if hostOrPath.contains("live-studio") || hostOrPath.contains("multilive") || hostOrPath.contains("live") {
            openStudioTool(.multiLive)
        } else if hostOrPath.contains("comment-dm") || hostOrPath.contains("manychat") {
            openStudioTool(.commentDm)
        } else if hostOrPath.contains("autopost") || hostOrPath.contains("auto-post") {
            openStudioTool(.autoPost)
        } else if hostOrPath.contains("toolkit") || hostOrPath.contains("bio") {
            openStudioTool(.toolkit)
        } else if hostOrPath.contains("academy") || hostOrPath.contains("coach") || hostOrPath.contains("learn") {
            openStudioTool(.academy)
        } else if hostOrPath.contains("post") || hostOrPath.contains("creator-campaign") {
            openStudioTool(.postAndEarn)
        } else if hostOrPath.contains("reel") {
            selectedTab = .reels
        } else if hostOrPath.contains("chat") || hostOrPath.contains("messenger") {
            let queryConvId = queryItems.first(where: {
                let n = $0.name.lowercased()
                return n == "conversation_id" || n == "chat_uuid" || n == "conversation_uuid"
            })?.value
            let pathSegments = url.pathComponents.filter { $0 != "/" && !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            let pathConvId: String? = {
                let hostLower = (url.host ?? "").lowercased()
                if (hostLower == "chats" || hostLower == "chat" || hostLower == "messenger"), let first = pathSegments.first {
                    return first
                }
                if let idx = pathSegments.firstIndex(where: {
                    let l = $0.lowercased()
                    return l == "chats" || l == "chat" || l == "messenger"
                }), pathSegments.index(after: idx) < pathSegments.endIndex {
                    return pathSegments[pathSegments.index(after: idx)]
                }
                return nil
            }()
            if let targetId = PartnerURLNormalizer.cleanNonNullString(queryConvId ?? pathConvId) {
                openConversationById(targetId)
            } else {
                selectedTab = .chats
            }
        } else if hostOrPath.contains("wallet") {
            selectedTab = .wallet
        } else if hostOrPath.contains("vault") || hostOrPath.contains("loyalty") {
            selectedTab = .loyaltyVault
        } else if hostOrPath.contains("brand") {
            openStudioTool(.myBrands)
        } else if hostOrPath.contains("plan") || hostOrPath.contains("subscription") || hostOrPath.contains("pro") {
            openCloudPlansSheet()
        } else if hostOrPath.contains("boost") || hostOrPath.contains("expert") {
            openStudioTool(.expertBoost)
        }
    }

    // MARK: - Banner Feedback & Currency Helper

    func showBanner(_ message: String, isError: Bool = false) {
        bannerDismissTask?.cancel()
        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
            self.bannerMessage = message
            self.bannerIsError = isError
        }
        if isError {
            PartnerHaptics.warning()
        } else {
            PartnerHaptics.success()
        }
        bannerDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_600_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.25)) {
                    self?.bannerMessage = nil
                }
            }
        }
    }

    func setDisplayCurrency(_ currency: PartnerDisplayCurrency) {
        selectedDisplayCurrency = currency
        defaults.set(currency.rawValue, forKey: CacheKey.displayCurrency)
        PartnerHaptics.lightImpact()
    }

    func formattedWalletAmount(_ aedAmount: Double) -> String {
        AEDFormatter.converted(
            aedAmount: aedAmount,
            to: selectedDisplayCurrency,
            rates: walletSummary.currencyRates
        )
    }

    // MARK: - Authentication Actions

    func signIn(identifier: String, password: String, phoneE164: String? = nil) async -> Bool {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !(phoneE164 ?? "").isEmpty else {
            authErrorMessage = "Please enter your email or mobile number."
            return false
        }
        guard !password.isEmpty else {
            authErrorMessage = "Please enter your password."
            return false
        }

        isAuthenticating = true
        authErrorMessage = nil
        defer { isAuthenticating = false }

        do {
            let session = try await api.login(identifier: trimmed, password: password, phoneE164: phoneE164)
            applyAuthenticatedSession(session)
            showBanner("Signed in as \(session.user.name)")
            await refreshAllData()
            return true
        } catch {
            authErrorMessage = error.localizedDescription
            return false
        }
    }

    func registerAccount(name: String, email: String, phone: String, password: String) async -> Bool {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else {
            authErrorMessage = "Please enter your full name."
            return false
        }
        guard cleanEmail.contains("@") else {
            authErrorMessage = "Please enter a valid email address."
            return false
        }
        guard password.count >= 8 else {
            authErrorMessage = "Password must be at least 8 characters."
            return false
        }

        isAuthenticating = true
        authErrorMessage = nil
        defer { isAuthenticating = false }

        do {
            let session = try await api.register(name: cleanName, email: cleanEmail, phone: phone, password: password)
            applyAuthenticatedSession(session)
            showBanner("Welcome to Lipslay Partner Hub, \(session.user.name)!")
            await refreshAllData()
            return true
        } catch {
            authErrorMessage = error.localizedDescription
            return false
        }
    }

    func handleSignInWithApple(_ result: Result<ASAuthorization, Error>) async {
        switch result {
        case .failure(let error):
            let nsError = error as NSError
            if nsError.code == ASAuthorizationError.canceled.rawValue {
                return
            }
            authErrorMessage = "Sign in with Apple could not be completed. Please try again."

        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken,
                  let identityToken = String(data: tokenData, encoding: .utf8) else {
                authErrorMessage = "Unable to read Apple identity token."
                return
            }

            let authCode = credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            var formattedName: String?
            if let fullName = credential.fullName {
                let formatter = PersonNameComponentsFormatter()
                let rendered = formatter.string(from: fullName).trimmingCharacters(in: .whitespacesAndNewlines)
                if !rendered.isEmpty {
                    formattedName = rendered
                }
            }

            isAuthenticating = true
            authErrorMessage = nil
            defer { isAuthenticating = false }

            do {
                let session = try await api.signInWithApple(
                    identityToken: identityToken,
                    authorizationCode: authCode,
                    fullName: formattedName,
                    email: credential.email,
                    appleUserIdentifier: credential.user
                )
                applyAuthenticatedSession(session)
                showBanner("Signed in with Apple")
                await refreshAllData()
            } catch {
                authErrorMessage = error.localizedDescription
            }
        }
    }

    func completeOAuthTokenSignIn(
        token: String,
        queryItems: [URLQueryItem] = [],
        providerLabel: String = "Google"
    ) async -> Bool {
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty else {
            authErrorMessage = "\(providerLabel) sign-in did not return an access token."
            return false
        }

        isAuthenticating = true
        authErrorMessage = nil
        defer { isAuthenticating = false }

        do {
            let session = try await api.completeOAuthSession(
                token: cleanToken,
                fallbackQueryItems: queryItems
            )
            applyAuthenticatedSession(session)
            showBanner("Signed in with \(providerLabel)")
            await refreshAllData()
            return true
        } catch {
            authErrorMessage = error.localizedDescription
            return false
        }
    }

    func sendAuthOtpCode(
        identifier: String,
        channel: String,
        isRegisterMode: Bool,
        name: String? = nil
    ) async -> Bool {
        let cleanId = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if channel == "email" {
            guard cleanId.contains("@") else {
                authErrorMessage = "Please enter a valid email address."
                return false
            }
        } else {
            guard cleanId.filter(\.isNumber).count >= 7 else {
                authErrorMessage = "Please enter a valid mobile number."
                return false
            }
        }
        if isRegisterMode {
            let cleanName = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard cleanName.count >= 2 else {
                authErrorMessage = "Please enter your full name."
                return false
            }
        }

        isAuthenticating = true
        authErrorMessage = nil
        defer { isAuthenticating = false }

        do {
            let resp = try await api.sendAuthOtp(
                identifier: cleanId,
                channel: channel,
                purpose: isRegisterMode ? "register" : "login",
                name: name
            )
            showBanner(resp.message)
            return true
        } catch {
            authErrorMessage = error.localizedDescription
            return false
        }
    }

    func verifyAuthOtpCode(
        identifier: String,
        channel: String,
        otpCode: String,
        name: String? = nil
    ) async -> Bool {
        let cleanOtp = otpCode.trimmingCharacters(in: .whitespacesAndNewlines).filter(\.isNumber)
        guard cleanOtp.count >= 4 else {
            authErrorMessage = "Please enter the verification code sent to you."
            return false
        }

        isAuthenticating = true
        authErrorMessage = nil
        defer { isAuthenticating = false }

        do {
            let session = try await api.verifyAuthOtp(
                identifier: identifier,
                channel: channel,
                otpCode: cleanOtp,
                name: name
            )
            applyAuthenticatedSession(session)
            showBanner("Verified & signed in as \(session.user.name)!")
            await refreshAllData()
            return true
        } catch {
            authErrorMessage = error.localizedDescription
            return false
        }
    }

    func requestPasswordResetCode(identifier: String, phoneE164: String? = nil) async -> Bool {
        let cleanId = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTarget = PartnerURLNormalizer.cleanNonNullString(phoneE164) ?? cleanId
        guard !effectiveTarget.isEmpty else {
            authErrorMessage = "Please enter your registered email or mobile number."
            return false
        }

        isAuthenticating = true
        authErrorMessage = nil
        defer { isAuthenticating = false }

        do {
            let resp = try await api.requestPasswordReset(identifier: effectiveTarget, phoneE164: phoneE164)
            showBanner(resp.message)
            return true
        } catch {
            authErrorMessage = error.localizedDescription
            return false
        }
    }

    func confirmPasswordResetWithCode(
        identifier: String,
        code: String,
        newPassword: String,
        phoneE164: String? = nil
    ) async -> Bool {
        let cleanCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanCode.count >= 4 else {
            authErrorMessage = "Please enter the reset code sent to your email or phone."
            return false
        }
        guard newPassword.count >= 8 else {
            authErrorMessage = "New password must be at least 8 characters."
            return false
        }

        isAuthenticating = true
        authErrorMessage = nil
        defer { isAuthenticating = false }

        let effectiveTarget = PartnerURLNormalizer.cleanNonNullString(phoneE164) ?? identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let resp = try await api.confirmPasswordReset(
                identifier: effectiveTarget,
                code: cleanCode,
                newPassword: newPassword,
                phoneE164: phoneE164
            )
            showBanner(resp.message)
            return true
        } catch {
            authErrorMessage = error.localizedDescription
            return false
        }
    }

    func signOut() async {
        PartnerVoipCallManager.shared.stopIncomingCallWatcher()
        if PartnerVoipCallManager.shared.activeCall != nil || PartnerVoipCallManager.shared.incomingCall != nil {
            PartnerVoipCallManager.shared.endActiveOrIncomingCall()
        }
        await PartnerPushNotificationManager.shared.unbindCurrentTokensBeforeLogout()
        await api.logout()
        resetToGuestState()
        showBanner("Signed out safely.")
    }

    private func applyAuthenticatedSession(_ session: AuthSession) {
        self.isAuthenticated = true
        self.currentUser = session.user
        self.showAuthSheet = false
        self.authErrorMessage = nil
        startScheduledMessagesAutoDispatcher()
        PartnerVoipCallManager.shared.startIncomingCallWatcherIfNeeded()
        PartnerVoipCallManager.shared.syncVoipTokenIfAuthenticated()
        Task {
            await PartnerPushNotificationManager.shared.syncApnsTokenIfAuthenticated()
            await handleAppForegroundContactsHeartbeatAndSync(forceSync: true)
        }
    }

    private func resetToGuestState() {
        PartnerVoipCallManager.shared.stopIncomingCallWatcher()
        PartnerSoketiRealtimeClient.shared.disconnect()
        scheduledDispatcherTask?.cancel()
        scheduledDispatcherTask = nil
        let signedOutUserId = self.currentUser?.id
        Self.clearMessengerDiskCache(userId: signedOutUserId)
        for task in typingExpiryTasks.values {
            task.cancel()
        }
        typingExpiryTasks.removeAll()
        typingConversationIds.removeAll()
        keychain.clearAll()
        for key in CacheKey.allUserScopedKeys {
            defaults.removeObject(forKey: key)
        }
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(CacheKey.prefix) {
            defaults.removeObject(forKey: key)
        }

        self.isAuthenticated = false
        self.currentUser = nil
        self.isStudioShowingSubTool = false
        self.showQuickCreateSheet = false
        self.selectedDisplayCurrency = .aed
        self.offers = MarketplaceOffer.deduplicate(Self.curatedStarterCatalog)
        self.creatorCampaigns = CreatorCampaign.deduplicate(Self.curatedCreatorCampaigns)
        self.conversations = []
        self.messengerPath = []
        self.messagesByConversation = [:]
        self.messengerStatusUsers = []
        self.starredMessages = []
        self.callHistory = []
        self.vaultedConversationIds = []
        self.isVaultUnlocked = false
        self.scheduledMessages = []
        self.reelCommentsById = [:]
        self.vipLoyaltyStatus = PartnerVipLoyaltyStatus()
        self.customPromoCodeInput = ""
        self.latestGeneratedLink = nil
        self.savedLinksHistory = []
        self.analytics = PartnerAnalyticsResponse()
        self.creatorPostSummary = CreatorPostSummary()
        self.creatorPosts = []
        self.postUrlInput = ""
        self.socialAccounts = Self.defaultSocialAccounts()
        self.autoPostQueue = []
        self.winningRadar = Self.curatedWinningRadar
        self.latestInstantAutoPost = nil
        self.bioProfile = BioShopProfile()
        self.toolkitStandeeInfo = CreatorQrStandeeInfo()
        self.namedPromoCodes = []
        self.aiGeneratedScripts = []
        self.academyLanguage = .en
        self.academyData = Self.curatedAcademyContent(
            for: .en,
            completedLessonIds: [],
            isCertified: false,
            hasConnectedSocial: false,
            hasBioHandle: false
        )
        self.aiCoachMessages = [
            AiCoachChatTurn(
                isUser: false,
                message: Self.welcomeCoachPrompt(for: .en),
                suggestedPrompts: Self.defaultCoachSuggestions(for: .en),
                createdAt: "24/7 AI Coach"
            )
        ]
        self.quickLeadSummary = QuickLeadSummary()
        self.quickLeads = []
        self.preselectedQuickLeadOfferRef = ""
        self.commentDmRules = []
        self.commentDmMatchedTotal = 0
        self.commentDmSentTotal = 0
        self.commentDmAutoLeadsTotal = 0
        self.latestCommentDmSimulation = nil
        self.liveDestinations = Self.defaultLiveDestinations()
        self.myLiveSessions = []
        self.liveActiveStreams = []
        self.activeLiveSession = Self.defaultLiveSession(partnerCode: nil)
        self.expertBoost = ExpertBoostState(isEnabled: false, commissionPct: 10.0)
        self.walletSummary = WalletSummaryResponse()
        self.marketplaceSummary = MarketplaceSummary()
        self.subscriptionStatus = SubscriptionStatusResponse()
        self.showCloudPlansSheet = false
        self.showQuotaNoticeAlert = false
        self.quotaExceededAlertMessage = nil
        self.activeProcessingPlanCode = nil
        self.lastAutoContactsSyncDate = nil
        AffiliateContactSyncService.clearCachedState(from: defaults)
        self.smartContactsState = AffiliateSmartContactsState(
            permissionStatus: AffiliateContactSyncService.currentAuthorizationStatusString()
        )
        self.showSmartContactsSheet = false
        self.prefilledQuickLeadContact = nil
        self.blockedLiveSenderNames = []
        self.blockedReelCreatorKeys = []
        self.blockedReelCommentUserKeys = []
        self.hiddenReelIds = []
    }

    // MARK: - Affiliate Contacts & Referral Hub Actions (`LOCK-173`)

    func startContactStoreChangeObserverIfAuthorized() {
        let authorized = AffiliateContactSyncService.isContactsAuthorized()
        let privacyEnabled = AffiliateContactSyncService.isContactsPrivacyEnabled(from: defaults)
        guard authorized && privacyEnabled else {
            contactStoreDebounceTask?.cancel()
            contactStoreDebounceTask = nil
            if let observer = contactStoreObserver {
                NotificationCenter.default.removeObserver(observer)
                contactStoreObserver = nil
            }
            return
        }

        guard contactStoreObserver == nil else { return }
        contactStoreObserver = NotificationCenter.default.addObserver(
            forName: .CNContactStoreDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleDebouncedContactStoreRefresh()
            }
        }
    }

    private func scheduleDebouncedContactStoreRefresh() {
        contactStoreDebounceTask?.cancel()
        contactStoreDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let self else { return }
            guard AffiliateContactSyncService.isContactsAuthorized(),
                  AffiliateContactSyncService.isContactsPrivacyEnabled(from: self.defaults) else {
                return
            }
            await self.syncAffiliateContactsNow(showBannerFeedback: false)
        }
    }

    func openSmartContactsModal(initialTab: Int = 0) {
        PartnerHaptics.lightImpact()
        smartContactsState.permissionStatus = AffiliateContactSyncService.currentAuthorizationStatusString()
        smartContactsInitialTab = min(2, max(0, initialTab))
        showSmartContactsSheet = true
    }

    func requestAndSyncAffiliateContacts() async -> Bool {
        AffiliateContactSyncService.setContactsPrivacyEnabled(true, in: defaults)
        let granted = await contactSyncService.requestContactsAccess()
        let permStatus = AffiliateContactSyncService.currentAuthorizationStatusString()
        smartContactsState.permissionStatus = permStatus
        if isAuthenticated {
            await contactSyncService.reportPermissionTelemetry(permissionStatus: permStatus)
        }
        if granted {
            startContactStoreChangeObserverIfAuthorized()
            await syncAffiliateContactsNow(showBannerFeedback: true)
        } else {
            showBanner("Contacts permission declined — you can enable it anytime in iPhone Settings.", isError: true)
        }
        return granted
    }

    func syncAffiliateContactsNow(showBannerFeedback: Bool = true) async {
        let permStatus = AffiliateContactSyncService.currentAuthorizationStatusString()
        smartContactsState.permissionStatus = permStatus
        guard permStatus == "granted" else {
            if isAuthenticated {
                await contactSyncService.reportPermissionTelemetry(permissionStatus: permStatus)
            }
            if showBannerFeedback {
                showBanner("Allow Contacts access first to find people you know.", isError: true)
            }
            return
        }
        guard AffiliateContactSyncService.isContactsPrivacyEnabled(from: defaults) else {
            if showBannerFeedback {
                showBanner("Contacts access is turned off in Privacy Settings.", isError: true)
            }
            return
        }
        if smartContactsState.isSyncing { return }

        startContactStoreChangeObserverIfAuthorized()
        smartContactsState.isSyncing = true
        let updated = await contactSyncService.syncContactsToServer(
            currentUserId: isAuthenticated ? currentUser?.id : nil,
            permissionStatus: "granted"
        )
        lastAutoContactsSyncDate = Date()
        smartContactsState = updated
        if showBannerFeedback {
            showBanner("Updated \(updated.totalSynced) contacts • \(updated.onLipslayContacts.count) on Lipslay • \(updated.inviteContacts.count) ready to invite!")
        }
    }

    func setContactsPrivacyEnabled(_ enabled: Bool) async {
        AffiliateContactSyncService.setContactsPrivacyEnabled(enabled, in: defaults)
        if !enabled {
            startContactStoreChangeObserverIfAuthorized()
            AffiliateContactSyncService.clearCachedState(from: defaults)
            smartContactsState = AffiliateSmartContactsState(
                permissionStatus: AffiliateContactSyncService.currentAuthorizationStatusString()
            )
            showBanner("Contacts access turned off in Lipslay Partner Hub.")
        } else {
            if AffiliateContactSyncService.isContactsAuthorized() {
                startContactStoreChangeObserverIfAuthorized()
                await syncAffiliateContactsNow(showBannerFeedback: true)
            } else {
                _ = await requestAndSyncAffiliateContacts()
            }
        }
    }

    func deleteSavedContacts() async {
        let deleted = await contactSyncService.deleteSavedContacts()
        smartContactsState = AffiliateSmartContactsState(
            permissionStatus: AffiliateContactSyncService.currentAuthorizationStatusString()
        )
        lastAutoContactsSyncDate = nil
        if deleted {
            showBanner("Saved contacts deleted from Lipslay servers.")
        } else {
            showBanner("Cleared local contacts; server cleanup will retry when online.", isError: true)
        }
    }

    func handleAppForegroundContactsHeartbeatAndSync(forceSync: Bool = false) async {
        let permStatus = AffiliateContactSyncService.currentAuthorizationStatusString()
        smartContactsState.permissionStatus = permStatus
        startContactStoreChangeObserverIfAuthorized()

        var serverForceSync = false
        if isAuthenticated {
            await contactSyncService.reportPermissionTelemetry(permissionStatus: permStatus)
            serverForceSync = await contactSyncService.sendAffiliateHeartbeat(
                isForeground: true,
                permissionStatus: permStatus
            )
        }

        guard permStatus == "granted",
              AffiliateContactSyncService.isContactsPrivacyEnabled(from: defaults) else {
            return
        }
        let elapsed = lastAutoContactsSyncDate.map { Date().timeIntervalSince($0) } ?? 999_999
        if forceSync || serverForceSync || smartContactsState.totalSynced == 0 || elapsed >= 90 {
            await syncAffiliateContactsNow(showBannerFeedback: false)
        }
    }

    func handleAppBackgroundHeartbeat() async {
        guard isAuthenticated else { return }
        let permStatus = AffiliateContactSyncService.currentAuthorizationStatusString()
        _ = await contactSyncService.sendAffiliateHeartbeat(
            isForeground: false,
            permissionStatus: permStatus
        )
    }

    func applySmartContactToQuickLead(_ item: AffiliateSyncedContactItem) {
        let city = AffiliateSyncedContactItem.detectUaeCity(name: item.name, phone: item.phone)
        prefilledQuickLeadContact = AffiliateQuickLeadPrefill(
            name: item.name,
            phone: item.phone,
            city: city
        )
        showSmartContactsSheet = false
        showQuickCreateSheet = false
        if !showQuickLeadSheet {
            openStudioTool(.quickLead)
        }
        showBanner("Loaded \(item.name) (\(city)) into 10s Quick Lead (50% CPA)!")
    }

    func openChatWithSyncedContact(_ item: AffiliateSyncedContactItem) async {
        guard isAuthenticated else {
            showSmartContactsSheet = false
            showAuthSheet = true
            return
        }
        showSmartContactsSheet = false
        if item.matchedUserId > 0,
           let existing = conversations.first(where: { $0.peerUserId == item.matchedUserId }) {
            selectedTab = .chats
            messengerPath = [existing]
            return
        }
        isOpeningDirectChat = true
        defer { isOpeningDirectChat = false }
        do {
            let result = try await api.openDirectChat(
                peerUserId: item.matchedUserId > 0 ? item.matchedUserId : nil,
                offerId: nil,
                identifier: item.matchedUserId > 0 ? nil : item.phone,
                initialMessage: nil,
                openSupport: false,
                fallbackPeerName: item.name,
                fallbackPeerAvatar: nil,
                currentUserId: currentUser?.id
            )
            applyOpenedDirectChat(result)
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    private func handlePotentialUnauthorized(_ error: Error) {
        if let apiError = error as? PartnerApiError, apiError.isUnauthorized {
            resetToGuestState()
        }
    }

    @discardableResult
    func handlePotentialQuotaExceeded(_ error: Error) -> Bool {
        guard let apiError = error as? PartnerApiError, apiError.quotaExceeded else {
            return false
        }
        let rawMsg = apiError.message.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanMsg: String
        if rawMsg.isEmpty
            || rawMsg.localizedCaseInsensitiveContains("upgrade")
            || rawMsg.localizedCaseInsensitiveContains("subscribe") {
            cleanMsg = "You've reached your monthly cloud automation quota for this cycle. Partner links, WhatsApp sharing, and 50% Quick Leads remain unlimited and free!"
        } else {
            cleanMsg = rawMsg
        }
        self.quotaExceededAlertMessage = cleanMsg
        self.showQuotaNoticeAlert = true
        PartnerHaptics.warning()
        Task {
            await loadSubscriptionStatus()
        }
        return true
    }

    // MARK: - 1. Marketplace Methods (Deduplicated + Offline Cache + Sort)

    var filteredOffers: [MarketplaceOffer] {
        let trimmedSearch = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        let matching = offers.filter { offer in
            let matchesCategory = selectedPartnerCategory.matches(offer: offer)
            guard matchesCategory else { return false }

            if trimmedSearch.isEmpty {
                return true
            }
            return offer.title.localizedCaseInsensitiveContains(trimmedSearch)
                || offer.subtitle.localizedCaseInsensitiveContains(trimmedSearch)
                || offer.projectName.localizedCaseInsensitiveContains(trimmedSearch)
                || offer.chatPeerName.localizedCaseInsensitiveContains(trimmedSearch)
                || offer.city.localizedCaseInsensitiveContains(trimmedSearch)
                || offer.category.localizedCaseInsensitiveContains(trimmedSearch)
                || offer.domain.localizedCaseInsensitiveContains(trimmedSearch)
        }

        let sorted: [MarketplaceOffer]
        switch marketplaceSort {
        case .recommended:
            sorted = matching
        case .highestPct:
            sorted = matching.sorted { lhs, rhs in
                if abs(lhs.commissionPct - rhs.commissionPct) > 0.01 {
                    return lhs.commissionPct > rhs.commissionPct
                }
                return lhs.estEarningAed > rhs.estEarningAed
            }
        case .bestPayout:
            sorted = matching.sorted { lhs, rhs in
                if abs(lhs.estEarningAed - rhs.estEarningAed) > 0.01 {
                    return lhs.estEarningAed > rhs.estEarningAed
                }
                return lhs.commissionPct > rhs.commissionPct
            }
        case .expertsFirst:
            sorted = matching.sorted { lhs, rhs in
                if lhs.isExpertSpecialist != rhs.isExpertSpecialist {
                    return lhs.isExpertSpecialist && !rhs.isExpertSpecialist
                }
                return lhs.estEarningAed > rhs.estEarningAed
            }
        }

        return MarketplaceOffer.deduplicate(sorted)
    }

    func selectCategory(_ category: PartnerCategory) {
        guard selectedPartnerCategory != category else { return }
        PartnerHaptics.lightImpact()
        selectedPartnerCategory = category
        Task { await loadMarketplace() }
    }

    func loadMarketplace() async {
        isLoadingMarketplace = true
        defer { isLoadingMarketplace = false }

        let cleanSearch = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let isUnfilteredCatalog = (selectedPartnerCategory == .all && cleanSearch.isEmpty)

        do {
            let response = try await api.fetchMarketplace(
                category: selectedPartnerCategory,
                search: cleanSearch.isEmpty ? nil : cleanSearch
            )
            self.isOfflineCachedMode = false
            self.marketplaceErrorMessage = nil
            self.marketplaceSummary = response.summary

            let deduplicated = MarketplaceOffer.deduplicate(response.offers)
            if !deduplicated.isEmpty {
                self.offers = deduplicated
                if isUnfilteredCatalog {
                    Self.saveCachedMarketplace(
                        MarketplaceResponse(
                            summary: response.summary,
                            categories: response.categories,
                            offers: deduplicated
                        ),
                        to: defaults
                    )
                }
            } else if isUnfilteredCatalog {
                if let cached = Self.readCachedMarketplace(from: defaults), !cached.offers.isEmpty {
                    self.offers = MarketplaceOffer.deduplicate(cached.offers)
                } else {
                    self.offers = MarketplaceOffer.deduplicate(Self.curatedStarterCatalog)
                }
            } else {
                // Specific category/search returned 0 server matches — keep empty so user sees clear Reset Filters UI
                self.offers = []
            }
        } catch {
            handlePotentialUnauthorized(error)
            self.isOfflineCachedMode = true
            self.marketplaceErrorMessage = error.localizedDescription

            if let cached = Self.readCachedMarketplace(from: defaults), !cached.offers.isEmpty {
                self.offers = MarketplaceOffer.deduplicate(cached.offers)
            } else if offers.isEmpty {
                self.offers = MarketplaceOffer.deduplicate(Self.curatedStarterCatalog)
            }
        }
    }

    func copyTextToClipboard(_ text: String, confirmation: String) {
        UIPasteboard.general.string = text
        showBanner(confirmation)
    }

    func openOfferInLinkStudio(_ offer: MarketplaceOffer) {
        selectedOfferId = offer.offerRef
        selectedProjectSlug = offer.projectSlug
        if let defaultCode = PartnerURLNormalizer.cleanNonNullString(offer.defaultPromoCode),
           customPromoCodeInput.isEmpty {
            customPromoCodeInput = defaultCode
        }
        openStudioTool(.linkStudio)
    }

    // MARK: - 2. Universal Messenger & Calling Actions (`LOCK-125` Canonical 1:1 Thread + Numeric ID Resolution)

    var filteredConversations: [MessengerConversation] {
        conversations.filter { conv in
            guard !vaultedConversationIds.contains(conv.id) else { return false }
            let matchesFilter: Bool
            switch messengerFilter {
            case "Unread":
                matchesFilter = conv.unreadCount > 0
            case "Experts & Brands":
                matchesFilter = conv.isExpertOrBrand
            case "Groups":
                matchesFilter = conv.isGroup || conv.isBroadcast
            case "Support":
                matchesFilter = conv.isSupport
            default:
                matchesFilter = true
            }
            guard matchesFilter else { return false }

            let q = messengerSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !q.isEmpty else { return true }
            return conv.peerName.localizedCaseInsensitiveContains(q)
                || conv.lastMessagePreview.localizedCaseInsensitiveContains(q)
                || conv.peerRole.localizedCaseInsensitiveContains(q)
                || conv.peerPhone.localizedCaseInsensitiveContains(q)
        }
    }

    func filterPillCount(_ filter: String) -> Int {
        let unvaulted = conversations.filter { !vaultedConversationIds.contains($0.id) }
        switch filter {
        case "All": return unvaulted.count
        case "Unread": return unvaulted.filter { $0.unreadCount > 0 }.count
        case "Experts & Brands": return unvaulted.filter { $0.isExpertOrBrand }.count
        case "Groups": return unvaulted.filter { $0.isGroup || $0.isBroadcast }.count
        case "Support": return unvaulted.filter { $0.isSupport }.count
        default: return 0
        }
    }

    func openConversationById(_ rawId: String) {
        let target = rawId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else {
            selectedTab = .chats
            return
        }
        selectedTab = .chats
        if let match = conversations.first(where: {
            $0.id.caseInsensitiveCompare(target) == .orderedSame
                || $0.uuid.caseInsensitiveCompare(target) == .orderedSame
                || ($0.numericId.map(String.init) == target)
        }) {
            messengerPath = [match]
            return
        }
        guard isAuthenticated else { return }
        Task {
            await loadConversations()
            if let match = self.conversations.first(where: {
                $0.id.caseInsensitiveCompare(target) == .orderedSame
                    || $0.uuid.caseInsensitiveCompare(target) == .orderedSame
                    || ($0.numericId.map(String.init) == target)
            }) {
                self.selectedTab = .chats
                self.messengerPath = [match]
            }
        }
    }

    func loadConversations() async {
        guard isAuthenticated else { return }
        isLoadingConversations = true
        defer { isLoadingConversations = false }

        do {
            let fetched = try await api.fetchConversations(currentUserId: currentUser?.id)
            self.conversations = fetched
            persistMessengerDiskCache()
        } catch {
            if self.conversations.isEmpty,
               let cached = Self.readMessengerDiskCache(expectedUserId: currentUser?.id),
               !cached.conversations.isEmpty {
                self.conversations = cached.conversations
            }
            handlePotentialUnauthorized(error)
        }
    }

    /// Opens or reuses the canonical 1-on-1 Messenger thread directly from a Marketplace Offer Card or Detail Sheet.
    func openChatForOffer(_ offer: MarketplaceOffer) {
        guard isAuthenticated else {
            showAuthSheet = true
            showBanner("Sign in free to message \(offer.chatPeerName) directly.")
            return
        }

        PartnerHaptics.lightImpact()

        if let peerId = offer.chatPeerUserId, peerId > 0,
           let existing = conversations.first(where: { $0.peerUserId == peerId }) {
            selectedTab = .chats
            messengerPath = [existing]
            return
        }

        Task {
            isOpeningDirectChat = true
            defer { isOpeningDirectChat = false }

            do {
                let result = try await api.openDirectChat(
                    peerUserId: offer.chatPeerUserId,
                    offerId: offer.offerRef,
                    identifier: nil,
                    initialMessage: nil,
                    openSupport: offer.chatPeerUserId == nil,
                    fallbackPeerName: offer.chatPeerName,
                    fallbackPeerAvatar: offer.chatPeerAvatar,
                    currentUserId: currentUser?.id
                )
                applyOpenedDirectChat(result)
            } catch {
                handlePotentialUnauthorized(error)
                if let supportThread = conversations.first(where: { $0.isSupport }) {
                    selectedTab = .chats
                    messengerPath = [supportThread]
                } else {
                    showBanner(error.localizedDescription, isError: true)
                }
            }
        }
    }

    /// Starts or reuses a 1:1 thread by Mobile Phone, Email, or Partner Code (`LIPS-...`).
    func startNewDirectChat(identifier: String, initialMessage: String?) async -> Bool {
        guard isAuthenticated else {
            showAuthSheet = true
            return false
        }

        let cleaned = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            showBanner("Enter a mobile number, email, or LIPS-... partner code.", isError: true)
            return false
        }

        isOpeningDirectChat = true
        defer { isOpeningDirectChat = false }

        do {
            let result = try await api.openDirectChat(
                peerUserId: nil,
                offerId: nil,
                identifier: cleaned,
                initialMessage: initialMessage,
                openSupport: cleaned.lowercased() == "support" || cleaned.lowercased() == "support@lipslay.ae",
                fallbackPeerName: nil,
                fallbackPeerAvatar: nil,
                currentUserId: currentUser?.id
            )
            applyOpenedDirectChat(result)
            return true
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
            return false
        }
    }

    func openPartnerSupportChat() async {
        guard isAuthenticated else {
            showAuthSheet = true
            return
        }
        if let existingSupport = conversations.first(where: { $0.isSupport }) {
            selectedTab = .chats
            messengerPath = [existingSupport]
            return
        }

        isOpeningDirectChat = true
        defer { isOpeningDirectChat = false }

        do {
            let result = try await api.openDirectChat(
                peerUserId: nil,
                offerId: nil,
                identifier: "support",
                initialMessage: nil,
                openSupport: true,
                fallbackPeerName: "Lipslay Partner Support",
                fallbackPeerAvatar: nil,
                currentUserId: currentUser?.id
            )
            applyOpenedDirectChat(result)
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    private func applyOpenedDirectChat(_ result: OpenedDirectChatResult) {
        let conv = result.conversation
        upsertConversationAtTop(conv)
        if !result.initialMessages.isEmpty && (messagesByConversation[conv.id]?.isEmpty ?? true) {
            messagesByConversation[conv.id] = result.initialMessages
        }
        persistMessengerDiskCache()
        selectedTab = .chats
        messengerPath = [conv]
    }

    private func upsertConversationAtTop(_ conversation: MessengerConversation) {
        conversations.removeAll { existing in
            if existing.id == conversation.id { return true }
            if let n1 = existing.numericId, let n2 = conversation.numericId, n1 > 0, n1 == n2 {
                return true
            }
            if let p1 = existing.peerUserId, let p2 = conversation.peerUserId, p1 > 0, p1 == p2 {
                return true
            }
            return false
        }
        conversations.insert(conversation, at: 0)
    }

    func messages(for conversationId: String) -> [MessengerMessage] {
        messagesByConversation[conversationId] ?? []
    }

    func loadMessages(for conversation: MessengerConversation, deltaOnly: Bool = false) async {
        guard isAuthenticated else { return }

        if let idx = conversations.firstIndex(where: { $0.id == conversation.id }),
           conversations[idx].unreadCount > 0 {
            conversations[idx].unreadCount = 0
        }

        let currentList = messagesByConversation[conversation.id] ?? []
        let hasUnreadOutgoing = currentList.contains {
            $0.isMine && !$0.isRead && $0.readAt == nil && !$0.id.hasPrefix("local-")
        }
        let highestServerId: Int? = (deltaOnly && !hasUnreadOutgoing)
            ? currentList.compactMap(\.numericId).max()
            : nil

        do {
            let fetched = try await api.fetchMessages(
                conversation: conversation,
                afterId: highestServerId,
                currentUserId: currentUser?.id
            )

            if deltaOnly, let afterId = highestServerId, afterId > 0 {
                guard !fetched.isEmpty else { return }
                var merged = currentList
                let existingIds = Set(merged.map(\.id))
                for msg in fetched where !existingIds.contains(msg.id) {
                    merged.append(msg)
                }
                messagesByConversation[conversation.id] = merged
                persistMessengerDiskCache()
                if fetched.contains(where: { !$0.isMine }) {
                    clearTypingState(for: conversation)
                }
                if let newest = fetched.last {
                    updateConversationPreview(conversationId: conversation.id, preview: newest.body)
                    if !newest.isMine {
                        Task { await api.markConversationRead(conversation: conversation) }
                    }
                }
            } else {
                let pendingLocals = currentList.filter {
                    $0.id.hasPrefix("local-") && ($0.deliveryState == .sending || $0.deliveryState == .failed)
                }
                let combined = fetched + pendingLocals
                if messagesByConversation[conversation.id] != combined {
                    messagesByConversation[conversation.id] = combined
                    persistMessengerDiskCache()
                }
                if fetched.contains(where: { !$0.isMine }) {
                    clearTypingState(for: conversation)
                }
                if let newest = fetched.last {
                    updateConversationPreview(conversationId: conversation.id, preview: newest.body)
                }
                if !deltaOnly {
                    Task { await api.markConversationRead(conversation: conversation) }
                }
            }
        } catch {
            if (messagesByConversation[conversation.id] ?? []).isEmpty,
               let cachedMsgs = Self.readMessengerDiskCache(expectedUserId: currentUser?.id)?.messagesByConversation[conversation.id],
               !cachedMsgs.isEmpty {
                messagesByConversation[conversation.id] = cachedMsgs
            }
            handlePotentialUnauthorized(error)
        }
    }

    /// Sends a message with instant optimistic bubble + `FAILED` retry state (`LOCK-125` Rule 9).
    func sendChatMessage(
        in conversation: MessengerConversation,
        text: String,
        replyTo: MessengerMessage?
    ) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let localId = "local-\(UUID().uuidString)"
        let optimistic = MessengerMessage(
            id: localId,
            numericId: nil,
            conversationId: conversation.id,
            senderId: currentUser?.id,
            senderName: currentUser?.name ?? "Me",
            body: trimmed,
            replyToId: replyTo?.id,
            replyPreview: replyTo?.body,
            mediaUrl: nil,
            messageType: "text",
            isMine: true,
            createdAt: "Sending…",
            deliveryState: .sending
        )

        var list = messagesByConversation[conversation.id] ?? []
        list.append(optimistic)
        messagesByConversation[conversation.id] = list
        updateConversationPreview(conversationId: conversation.id, preview: trimmed)

        do {
            let delivered = try await api.sendMessage(
                conversation: conversation,
                body: trimmed,
                replyToId: replyTo?.id,
                replyPreview: replyTo?.body,
                currentUserId: currentUser?.id
            )
            replaceOptimisticMessage(in: conversation.id, localId: localId, with: delivered)
        } catch {
            handlePotentialUnauthorized(error)
            markOptimisticMessageFailed(in: conversation.id, localId: localId)
        }
    }

    func retryFailedMessage(_ failedMessage: MessengerMessage, in conversation: MessengerConversation) async {
        guard var list = messagesByConversation[conversation.id],
              let idx = list.firstIndex(where: { $0.id == failedMessage.id }) else {
            return
        }
        list[idx].deliveryState = .sending
        list[idx].createdAt = "Retrying…"
        messagesByConversation[conversation.id] = list

        do {
            let delivered: MessengerMessage
            if failedMessage.messageType.lowercased() == "audio",
               let rawMedia = failedMessage.mediaUrl,
               let fileUrl = URL(string: rawMedia),
               fileUrl.isFileURL,
               let m4aData = try? Data(contentsOf: fileUrl) {
                delivered = try await api.sendVoiceMessage(
                    conversation: conversation,
                    m4aData: m4aData,
                    durationSeconds: failedMessage.audioDurationSeconds ?? 1
                )
            } else {
                delivered = try await api.sendMessage(
                    conversation: conversation,
                    body: failedMessage.body,
                    replyToId: failedMessage.replyToId,
                    replyPreview: failedMessage.replyPreview,
                    currentUserId: currentUser?.id
                )
            }
            replaceOptimisticMessage(in: conversation.id, localId: failedMessage.id, with: delivered)
            PartnerHaptics.success()
        } catch {
            markOptimisticMessageFailed(in: conversation.id, localId: failedMessage.id)
            PartnerHaptics.warning()
        }
    }

    func sendPhotoAttachment(in conversation: MessengerConversation, jpegData: Data) async {
        let localId = "local-photo-\(UUID().uuidString)"
        let optimistic = MessengerMessage(
            id: localId,
            conversationId: conversation.id,
            senderId: currentUser?.id,
            senderName: currentUser?.name ?? "Me",
            body: "📷 Uploading photo…",
            messageType: "image",
            isMine: true,
            createdAt: "Sending…",
            deliveryState: .sending
        )
        var list = messagesByConversation[conversation.id] ?? []
        list.append(optimistic)
        messagesByConversation[conversation.id] = list

        do {
            let uploaded = try await api.sendPhotoMessage(conversation: conversation, jpegData: jpegData)
            replaceOptimisticMessage(in: conversation.id, localId: localId, with: uploaded)
            updateConversationPreview(conversationId: conversation.id, preview: "📷 Photo")
        } catch {
            markOptimisticMessageFailed(in: conversation.id, localId: localId)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func sendVoiceAttachment(
        in conversation: MessengerConversation,
        m4aData: Data,
        durationSeconds: Int
    ) async {
        let safeDuration = max(1, durationSeconds)
        let mins = safeDuration / 60
        let secs = safeDuration % 60
        let label = String(format: "🎤 Voice Note (%d:%02d)", mins, secs)
        let localId = "local-voice-\(UUID().uuidString)"

        let localTempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("partner_vn_\(UUID().uuidString).m4a")
        try? m4aData.write(to: localTempURL, options: .atomic)

        let optimistic = MessengerMessage(
            id: localId,
            conversationId: conversation.id,
            senderId: currentUser?.id,
            senderName: currentUser?.name ?? "Me",
            body: label,
            mediaUrl: localTempURL.absoluteString,
            messageType: "audio",
            isMine: true,
            createdAt: "Sending…",
            deliveryState: .sending,
            audioDurationSeconds: safeDuration
        )
        var list = messagesByConversation[conversation.id] ?? []
        list.append(optimistic)
        messagesByConversation[conversation.id] = list
        updateConversationPreview(conversationId: conversation.id, preview: label)

        do {
            let uploaded = try await api.sendVoiceMessage(
                conversation: conversation,
                m4aData: m4aData,
                durationSeconds: safeDuration
            )
            var resolved = uploaded
            if resolved.mediaUrl == nil {
                resolved.mediaUrl = localTempURL.absoluteString
            } else {
                try? FileManager.default.removeItem(at: localTempURL)
            }
            replaceOptimisticMessage(in: conversation.id, localId: localId, with: resolved)
        } catch {
            handlePotentialUnauthorized(error)
            markOptimisticMessageFailed(in: conversation.id, localId: localId)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    private func replaceOptimisticMessage(
        in conversationId: String,
        localId: String,
        with serverMessage: MessengerMessage
    ) {
        guard var list = messagesByConversation[conversationId] else { return }
        if let idx = list.firstIndex(where: { $0.id == localId }) {
            list[idx] = serverMessage
        } else if !list.contains(where: { $0.id == serverMessage.id }) {
            list.append(serverMessage)
        }
        messagesByConversation[conversationId] = list
        persistMessengerDiskCache()
    }

    private func markOptimisticMessageFailed(in conversationId: String, localId: String) {
        guard var list = messagesByConversation[conversationId],
              let idx = list.firstIndex(where: { $0.id == localId }) else {
            return
        }
        list[idx].deliveryState = .failed
        list[idx].createdAt = "Failed"
        messagesByConversation[conversationId] = list
        persistMessengerDiskCache()
    }

    private func updateConversationPreview(conversationId: String, preview: String) {
        guard let idx = conversations.firstIndex(where: { $0.id == conversationId }) else { return }
        conversations[idx].lastMessagePreview = preview
        conversations[idx].lastMessageAt = "Just now"
        let updated = conversations.remove(at: idx)
        conversations.insert(updated, at: 0)
    }

    // MARK: - 2B. Universal Messenger Guideline 1.2 UGC Moderation (Report / Block / Clear Chat)

    func reportConversation(_ conversation: MessengerConversation, reason: String) async {
        guard isAuthenticated else {
            showAuthSheet = true
            return
        }
        do {
            _ = try await api.reportUserOrContent(
                targetType: "conversation",
                targetId: conversation.id,
                reportedUserId: conversation.peerUserId,
                conversationId: conversation.uuid.isEmpty ? conversation.id : conversation.uuid,
                reason: reason,
                blockUser: false
            )
            PartnerHaptics.success()
            showBanner("Reported \(conversation.peerName) to Lipslay Trust & Safety (24h SLA).")
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func reportMessage(_ message: MessengerMessage, in conversation: MessengerConversation, reason: String) async {
        guard isAuthenticated else {
            showAuthSheet = true
            return
        }
        do {
            _ = try await api.reportUserOrContent(
                targetType: "message",
                targetId: message.id,
                reportedUserId: message.senderId ?? conversation.peerUserId,
                conversationId: conversation.uuid.isEmpty ? conversation.id : conversation.uuid,
                messageId: message.id,
                reason: reason,
                blockUser: false
            )
            PartnerHaptics.success()
            showBanner("Message reported to Lipslay Trust & Safety (24h SLA).")
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func blockUser(in conversation: MessengerConversation) async -> Bool {
        guard isAuthenticated else {
            showAuthSheet = true
            return false
        }
        do {
            if let peerId = conversation.peerUserId, peerId > 0 {
                _ = try await api.blockUser(userId: peerId)
            } else {
                _ = try await api.reportUserOrContent(
                    targetType: "user",
                    targetId: conversation.id,
                    reportedUserId: nil,
                    conversationId: conversation.uuid.isEmpty ? conversation.id : conversation.uuid,
                    reason: "User blocked conversation peer",
                    blockUser: true
                )
            }
            conversations.removeAll { $0.id == conversation.id }
            messagesByConversation.removeValue(forKey: conversation.id)
            messengerPath.removeAll { $0.id == conversation.id }
            PartnerHaptics.success()
            showBanner("Blocked \(conversation.peerName) and removed conversation.")
            return true
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
            return false
        }
    }

    func clearChat(for conversation: MessengerConversation) async {
        guard isAuthenticated else {
            showAuthSheet = true
            return
        }
        do {
            _ = try await api.clearArchiveConversation(conversation: conversation)
            messagesByConversation[conversation.id] = []
            if let idx = conversations.firstIndex(where: { $0.id == conversation.id }) {
                conversations[idx].lastMessagePreview = "Chat cleared"
                conversations[idx].unreadCount = 0
            }
            PartnerHaptics.success()
            showBanner("Chat history cleared.")
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func reportOrBlockLiveComment(
        _ comment: LiveChatMessageItem,
        sessionId: String,
        reason: String,
        blockUser: Bool
    ) async {
        guard isAuthenticated else {
            showAuthSheet = true
            return
        }
        do {
            _ = try await api.reportUserOrContent(
                targetType: "live_comment",
                targetId: comment.id,
                reportedUserId: nil,
                conversationId: sessionId,
                messageId: comment.id,
                reason: reason,
                blockUser: blockUser
            )
            if blockUser {
                let senderKey = comment.senderName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if !senderKey.isEmpty {
                    blockedLiveSenderNames.insert(senderKey)
                    defaults.set(Array(blockedLiveSenderNames), forKey: "lipslay.partnerhub.blocked_live_senders.v1")
                    activeLiveSession.chatMessages.removeAll {
                        $0.senderName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == senderKey
                    }
                }
                PartnerHaptics.success()
                showBanner("Blocked \(comment.senderName) and reported comment to Lipslay Trust & Safety.")
            } else {
                PartnerHaptics.success()
                showBanner("Live comment reported to Lipslay Trust & Safety (24h SLA).")
            }
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    // MARK: - 2C. Phase 4 Core-Chat Parity (Stories, Groups, Starred, Call Logs, Vault, Polls, Location, Docs, Scheduled, Reactions)

    func loadMessengerStatusFeed() async {
        guard isAuthenticated else { return }
        isLoadingStatusFeed = true
        defer { isLoadingStatusFeed = false }
        do {
            let env = try await api.fetchMessengerStatusFeed()
            let myId = currentUser?.id ?? 0
            if !env.users.isEmpty {
                self.messengerStatusUsers = env.users.map { u in
                    var copy = u
                    if myId > 0 && u.userId == myId {
                        copy.isMine = true
                    }
                    return copy
                }.sorted { $0.isMine && !$1.isMine }
            } else {
                var grouped: [String: PartnerMessengerStatusUser] = [:]
                for item in env.flatItems {
                    let key = item.userId > 0 ? "uid-\(item.userId)" : "name-\(item.userName)"
                    if var existing = grouped[key] {
                        existing.stories.append(item)
                        grouped[key] = existing
                    } else {
                        grouped[key] = PartnerMessengerStatusUser(
                            id: key,
                            userId: item.userId,
                            userName: item.userName,
                            userAvatar: item.userAvatar,
                            isMine: myId > 0 && item.userId == myId,
                            stories: [item]
                        )
                    }
                }
                self.messengerStatusUsers = grouped.values.sorted { lhs, rhs in
                    if lhs.isMine != rhs.isMine { return lhs.isMine }
                    if lhs.hasUnseenStories != rhs.hasUnseenStories { return lhs.hasUnseenStories }
                    return lhs.userName < rhs.userName
                }
            }
        } catch {
            handlePotentialUnauthorized(error)
        }
    }

    func publishTextStatus(text: String, backgroundHex: String) async throws {
        guard isAuthenticated else {
            showAuthSheet = true
            throw PartnerApiError(statusCode: 401, message: "Sign in to post a 24h status.")
        }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            throw PartnerApiError(statusCode: 422, message: "Enter a status message before posting.")
        }
        isPublishingStatus = true
        defer { isPublishingStatus = false }
        _ = try await api.createTextStatus(text: clean, backgroundColorHex: backgroundHex)
        PartnerHaptics.success()
        showBanner("24h status published!")
        await loadMessengerStatusFeed()
    }

    func publishPhotoStatus(jpegData: Data, caption: String) async throws {
        guard isAuthenticated else {
            showAuthSheet = true
            throw PartnerApiError(statusCode: 401, message: "Sign in to post a 24h photo status.")
        }
        isPublishingStatus = true
        defer { isPublishingStatus = false }
        _ = try await api.createPhotoStatus(jpegData: jpegData, caption: caption)
        PartnerHaptics.success()
        showBanner("24h photo status published!")
        await loadMessengerStatusFeed()
    }

    func markStorySeen(_ story: PartnerMessengerStatusItem) {
        for uIdx in messengerStatusUsers.indices {
            if let sIdx = messengerStatusUsers[uIdx].stories.firstIndex(where: { $0.id == story.id }) {
                messengerStatusUsers[uIdx].stories[sIdx].isSeen = true
            }
        }
        guard isAuthenticated else { return }
        Task {
            await api.markStorySeen(storyId: story.id)
        }
    }

    func createGroupOrBroadcast(
        name: String,
        participantIds: [Int],
        isBroadcast: Bool,
        initialMessage: String? = nil
    ) async throws {
        guard isAuthenticated else {
            showAuthSheet = true
            throw PartnerApiError(statusCode: 401, message: "Sign in first.")
        }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else {
            throw PartnerApiError(statusCode: 422, message: "Enter a \(isBroadcast ? "broadcast" : "group") name.")
        }
        isCreatingGroupOrBroadcast = true
        defer { isCreatingGroupOrBroadcast = false }
        let res = try await api.createGroupOrBroadcast(
            name: cleanName,
            participantIds: participantIds,
            isBroadcast: isBroadcast,
            initialMessage: initialMessage
        )
        var conv = res.conversation
        if isBroadcast { conv.isBroadcast = true } else { conv.isGroup = true }
        if conv.peerName.isEmpty || conv.peerName == "Lipslay Specialist" {
            conv.peerName = cleanName
        }
        upsertConversationAtTop(conv)
        if !res.initialMessages.isEmpty {
            messagesByConversation[conv.id] = res.initialMessages
        }
        PartnerHaptics.success()
        showBanner("\(isBroadcast ? "Broadcast" : "Group") \"\(cleanName)\" created!")
        messengerPath = [conv]
        Task { await loadConversations() }
    }

    func loadStarredMessages() async {
        guard isAuthenticated else { return }
        isLoadingStarredMessages = true
        defer { isLoadingStarredMessages = false }
        do {
            self.starredMessages = try await api.fetchStarredMessages()
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func loadCallHistory() async {
        guard isAuthenticated else { return }
        isLoadingCallHistory = true
        defer { isLoadingCallHistory = false }
        do {
            self.callHistory = try await api.fetchCallHistory()
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    // MARK: - PIN-Locked Chat Vault

    private static func hashVaultPin(_ pin: String) -> String {
        let digest = SHA256.hash(data: Data("lipslay.vault|\(pin)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func setupVaultPin(_ pin: String) -> Bool {
        let clean = pin.filter(\.isNumber)
        guard clean.count == 4 else { return false }
        defaults.set(Self.hashVaultPin(clean), forKey: CacheKey.vaultPinHash)
        isVaultUnlocked = true
        PartnerHaptics.success()
        return true
    }

    func verifyVaultPin(_ pin: String) -> Bool {
        let clean = pin.filter(\.isNumber)
        guard clean.count == 4,
              let stored = defaults.string(forKey: CacheKey.vaultPinHash),
              !stored.isEmpty else {
            return false
        }
        let ok = (Self.hashVaultPin(clean) == stored)
        if ok {
            isVaultUnlocked = true
            PartnerHaptics.success()
        } else {
            PartnerHaptics.warning()
        }
        return ok
    }

    func markVaultUnlockedByBiometrics() {
        isVaultUnlocked = true
        PartnerHaptics.success()
    }

    func lockVault() {
        isVaultUnlocked = false
    }

    func moveConversationToVault(_ conversation: MessengerConversation) {
        vaultedConversationIds.insert(conversation.id)
        defaults.set(Array(vaultedConversationIds), forKey: CacheKey.vaultedConversationIds)
        messengerPath.removeAll { $0.id == conversation.id }
        PartnerHaptics.success()
        showBanner("Moved \"\(conversation.peerName)\" to PIN-Locked Vault.")
    }

    func removeConversationFromVault(_ conversation: MessengerConversation) {
        vaultedConversationIds.remove(conversation.id)
        defaults.set(Array(vaultedConversationIds), forKey: CacheKey.vaultedConversationIds)
        PartnerHaptics.success()
        showBanner("Restored \"\(conversation.peerName)\" to Universal Chats.")
    }

    // MARK: - Polls, Location, Documents & Scheduled Outbox

    func sendPollMessage(
        in conversation: MessengerConversation,
        question: String,
        options: [String],
        allowMultiple: Bool
    ) async {
        let cleanQ = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOpts = options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !cleanQ.isEmpty, cleanOpts.count >= 2 else { return }

        let localId = "local-poll-\(UUID().uuidString)"
        let localPoll = PartnerMessengerPollData(
            question: cleanQ,
            options: cleanOpts.enumerated().map {
                PartnerMessengerPollOption(id: "\($0.offset)", text: $0.element, votesCount: 0, isSelectedByMe: false)
            },
            allowMultiple: allowMultiple
        )
        let optimistic = MessengerMessage(
            id: localId,
            conversationId: conversation.id,
            senderId: currentUser?.id,
            senderName: currentUser?.name ?? "Me",
            body: "📊 Poll: \(cleanQ)",
            messageType: "poll",
            isMine: true,
            createdAt: "Sending…",
            deliveryState: .sending,
            poll: localPoll
        )
        var list = messagesByConversation[conversation.id] ?? []
        list.append(optimistic)
        messagesByConversation[conversation.id] = list
        updateConversationPreview(conversationId: conversation.id, preview: "📊 Poll: \(cleanQ)")

        do {
            let sent = try await api.sendPollMessage(
                conversation: conversation,
                question: cleanQ,
                options: cleanOpts,
                allowMultiple: allowMultiple
            )
            replaceOptimisticMessage(in: conversation.id, localId: localId, with: sent)
            PartnerHaptics.success()
        } catch {
            handlePotentialUnauthorized(error)
            markOptimisticMessageFailed(in: conversation.id, localId: localId)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func voteOnPoll(
        message: MessengerMessage,
        option: PartnerMessengerPollOption,
        optionIndex: Int,
        in conversation: MessengerConversation
    ) async {
        guard isAuthenticated else {
            showAuthSheet = true
            return
        }
        guard !message.id.hasPrefix("local-") else { return }

        let prevList = messagesByConversation[conversation.id]
        if var list = prevList,
           let mIdx = list.firstIndex(where: { $0.id == message.id }),
           var poll = list[mIdx].poll {
            var nextOptions = poll.options
            for i in nextOptions.indices {
                if i == optionIndex {
                    let willSelect = !nextOptions[i].isSelectedByMe
                    nextOptions[i].isSelectedByMe = willSelect
                    nextOptions[i].votesCount = max(0, nextOptions[i].votesCount + (willSelect ? 1 : -1))
                } else if !poll.allowMultiple && nextOptions[i].isSelectedByMe {
                    nextOptions[i].isSelectedByMe = false
                    nextOptions[i].votesCount = max(0, nextOptions[i].votesCount - 1)
                }
            }
            poll.options = nextOptions
            poll.totalVotes = nextOptions.reduce(0) { $0 + $1.votesCount }
            list[mIdx].poll = poll
            messagesByConversation[conversation.id] = list
        }

        do {
            if let env = try await api.voteOnPoll(
                messageRef: message.effectiveMessageRef,
                optionId: option.id,
                optionIndex: optionIndex,
                optionText: option.text
            ) {
                if var list = messagesByConversation[conversation.id],
                   let mIdx = list.firstIndex(where: { $0.id == message.id }),
                   env.message.poll != nil {
                    list[mIdx].poll = env.message.poll
                    messagesByConversation[conversation.id] = list
                }
            }
            PartnerHaptics.lightImpact()
        } catch {
            if let prevList {
                messagesByConversation[conversation.id] = prevList
            }
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func sendLocationMessage(in conversation: MessengerConversation, location: PartnerMessageLocation) async {
        let label = location.address.isEmpty ? "📍 \(location.name)" : "📍 \(location.name) • \(location.address)"
        let localId = "local-loc-\(UUID().uuidString)"
        let optimistic = MessengerMessage(
            id: localId,
            conversationId: conversation.id,
            senderId: currentUser?.id,
            senderName: currentUser?.name ?? "Me",
            body: label,
            messageType: "location",
            isMine: true,
            createdAt: "Sending…",
            deliveryState: .sending,
            location: location
        )
        var list = messagesByConversation[conversation.id] ?? []
        list.append(optimistic)
        messagesByConversation[conversation.id] = list
        updateConversationPreview(conversationId: conversation.id, preview: "📍 \(location.name)")

        do {
            let sent = try await api.sendLocationMessage(conversation: conversation, location: location)
            replaceOptimisticMessage(in: conversation.id, localId: localId, with: sent)
            PartnerHaptics.success()
        } catch {
            handlePotentialUnauthorized(error)
            markOptimisticMessageFailed(in: conversation.id, localId: localId)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func sendDocumentAttachment(
        in conversation: MessengerConversation,
        fileData: Data,
        filename: String,
        mimeType: String
    ) async {
        let sizeStr = ByteCountFormatter.string(fromByteCount: Int64(fileData.count), countStyle: .file)
        let caption = "📄 \(filename)"
        let localId = "local-doc-\(UUID().uuidString)"
        let optimistic = MessengerMessage(
            id: localId,
            conversationId: conversation.id,
            senderId: currentUser?.id,
            senderName: currentUser?.name ?? "Me",
            body: caption,
            messageType: "document",
            isMine: true,
            createdAt: "Uploading…",
            deliveryState: .sending,
            attachmentFileName: filename,
            attachmentFileSize: sizeStr,
            attachmentMimeType: mimeType
        )
        var list = messagesByConversation[conversation.id] ?? []
        list.append(optimistic)
        messagesByConversation[conversation.id] = list
        updateConversationPreview(conversationId: conversation.id, preview: caption)

        do {
            var uploaded = try await api.sendDocumentMessage(
                conversation: conversation,
                fileData: fileData,
                filename: filename,
                mimeType: mimeType,
                caption: caption
            )
            if uploaded.attachmentFileSize == nil { uploaded.attachmentFileSize = sizeStr }
            replaceOptimisticMessage(in: conversation.id, localId: localId, with: uploaded)
            PartnerHaptics.success()
        } catch {
            handlePotentialUnauthorized(error)
            markOptimisticMessageFailed(in: conversation.id, localId: localId)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func scheduledMessages(for conversationId: String) -> [PartnerScheduledMessageItem] {
        scheduledMessages
            .filter { $0.conversationId == conversationId }
            .sorted { $0.scheduledAt < $1.scheduledAt }
    }

    func scheduleChatMessage(in conversation: MessengerConversation, text: String, scheduledAt: Date) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let item = PartnerScheduledMessageItem(
            id: UUID().uuidString,
            conversationId: conversation.id,
            conversationUuid: conversation.uuid,
            numericConversationId: conversation.numericId,
            peerName: conversation.peerName,
            body: clean,
            scheduledAt: scheduledAt
        )
        scheduledMessages.append(item)
        saveScheduledMessagesToDefaults()
        PartnerHaptics.success()
        let df = DateFormatter()
        df.timeStyle = .short
        df.dateStyle = .short
        showBanner("Scheduled for \(df.string(from: scheduledAt)).")
    }

    func cancelScheduledMessage(id: String) {
        scheduledMessages.removeAll { $0.id == id }
        saveScheduledMessagesToDefaults()
        PartnerHaptics.lightImpact()
    }

    func sendScheduledMessageNow(_ item: PartnerScheduledMessageItem) async {
        let conv = conversations.first(where: { $0.id == item.conversationId })
            ?? MessengerConversation(
                id: item.conversationId,
                numericId: item.numericConversationId,
                uuid: item.conversationUuid,
                peerName: item.peerName
            )
        do {
            let sent = try await api.sendMessage(
                conversation: conv,
                body: item.body,
                replyToId: nil,
                replyPreview: nil,
                scheduledAtIso: item.scheduledAtIso,
                currentUserId: currentUser?.id
            )
            scheduledMessages.removeAll { $0.id == item.id }
            saveScheduledMessagesToDefaults()
            var list = messagesByConversation[conv.id] ?? []
            if !list.contains(where: { $0.id == sent.id }) {
                list.append(sent)
                messagesByConversation[conv.id] = list
            }
            updateConversationPreview(conversationId: conv.id, preview: sent.body)
            PartnerHaptics.success()
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func processDueScheduledMessages() async {
        guard isAuthenticated, !scheduledMessages.isEmpty else { return }
        let now = Date()
        let dueItems = scheduledMessages.filter { $0.scheduledAt <= now }
        for item in dueItems {
            await sendScheduledMessageNow(item)
        }
    }

    private func startScheduledMessagesAutoDispatcher() {
        scheduledDispatcherTask?.cancel()
        scheduledDispatcherTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard !Task.isCancelled, let self else { break }
                await self.processDueScheduledMessages()
            }
        }
    }

    func isPeerTyping(in conversation: MessengerConversation) -> Bool {
        if typingConversationIds.contains(conversation.id) {
            return true
        }
        if !conversation.uuid.isEmpty && typingConversationIds.contains(conversation.uuid) {
            return true
        }
        if let numId = conversation.numericId, typingConversationIds.contains(String(numId)) {
            return true
        }
        return false
    }

    private func updateTypingState(conversationKey: String, isTyping: Bool) {
        let cleanKey = conversationKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty else { return }

        let keys = matchingConversationTypingKeys(for: cleanKey)
        for key in keys {
            typingExpiryTasks[key]?.cancel()
            typingExpiryTasks.removeValue(forKey: key)
        }

        if isTyping {
            for key in keys {
                typingConversationIds.insert(key)
            }
            typingExpiryTasks[cleanKey] = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { return }
                self?.clearTypingState(forKey: cleanKey)
            }
        } else {
            for key in keys {
                typingConversationIds.remove(key)
            }
        }
    }

    private func clearTypingState(for conversation: MessengerConversation) {
        typingExpiryTasks[conversation.id]?.cancel()
        typingExpiryTasks.removeValue(forKey: conversation.id)
        typingConversationIds.remove(conversation.id)
        if !conversation.uuid.isEmpty {
            typingExpiryTasks[conversation.uuid]?.cancel()
            typingExpiryTasks.removeValue(forKey: conversation.uuid)
            typingConversationIds.remove(conversation.uuid)
        }
        if let numId = conversation.numericId {
            let numKey = String(numId)
            typingExpiryTasks[numKey]?.cancel()
            typingExpiryTasks.removeValue(forKey: numKey)
            typingConversationIds.remove(numKey)
        }
    }

    private func clearTypingState(forKey rawKey: String) {
        let cleanKey = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty else { return }
        for key in matchingConversationTypingKeys(for: cleanKey) {
            typingExpiryTasks[key]?.cancel()
            typingExpiryTasks.removeValue(forKey: key)
            typingConversationIds.remove(key)
        }
    }

    private func matchingConversationTypingKeys(for rawKey: String) -> Set<String> {
        var keys: Set<String> = [rawKey]
        if let match = conversations.first(where: {
            $0.id.caseInsensitiveCompare(rawKey) == .orderedSame
                || $0.uuid.caseInsensitiveCompare(rawKey) == .orderedSame
                || ($0.numericId.map(String.init) == rawKey)
        }) {
            keys.insert(match.id)
            if !match.uuid.isEmpty {
                keys.insert(match.uuid)
            }
            if let numId = match.numericId {
                keys.insert(String(numId))
            }
        }
        return keys
    }

    private func startSoketiEventObserver() {
        soketiObserver = NotificationCenter.default.addObserver(
            forName: .partnerSoketiEventReceived,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let info = note.userInfo
            let eventName = ((info?["event"] as? String) ?? "").lowercased()
            let channel = (info?["channel"] as? String) ?? ""
            let convId = info?["conversation_id"] as? String
            let payload = info?["data"] as? [String: Any]
            let senderId = Self.extractInt(from: payload?["sender_id"] ?? payload?["user_id"] ?? payload?["sender_user_id"])
            let rawIsTyping = Self.extractBool(from: payload?["is_typing"])
            let rawIsRecording = Self.extractBool(from: payload?["is_recording"])

            Task { @MainActor [weak self] in
                guard let self, self.isAuthenticated else { return }
                if eventName.contains("status") || eventName.contains("story") {
                    await self.loadMessengerStatusFeed()
                    return
                }
                if eventName.contains("typing") {
                    if let senderId, let myId = self.currentUser?.id, senderId == myId {
                        return
                    }
                    let isTyping = (rawIsTyping ?? true) || (rawIsRecording ?? false)
                    let targetKey = Self.extractConversationKey(convId: convId, channel: channel)
                    if !targetKey.isEmpty {
                        self.updateTypingState(conversationKey: targetKey, isTyping: isTyping)
                    }
                    return
                }
                if eventName.contains("message") || eventName.contains("chat") || eventName.contains("poll") || eventName.contains("react") || convId != nil {
                    let targetKey = Self.extractConversationKey(convId: convId, channel: channel)
                    if !targetKey.isEmpty {
                        self.clearTypingState(forKey: targetKey)
                    }
                    if let activeConv = self.messengerPath.last {
                        await self.loadMessages(for: activeConv, deltaOnly: false)
                    }
                    await self.loadConversations()
                }
            }
        }
    }

    nonisolated private static func extractInt(from raw: Any?) -> Int? {
        if let i = raw as? Int { return i }
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String, let parsed = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return parsed
        }
        return nil
    }

    nonisolated private static func extractBool(from raw: Any?) -> Bool? {
        if let b = raw as? Bool { return b }
        if let n = raw as? NSNumber { return n.boolValue }
        if let s = raw as? String {
            switch s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "1", "true", "yes": return true
            case "0", "false", "no": return false
            default: return nil
            }
        }
        return nil
    }

    nonisolated private static func extractConversationKey(convId: String?, channel: String) -> String {
        if let cleanConv = convId?.trimmingCharacters(in: .whitespacesAndNewlines), !cleanConv.isEmpty {
            return cleanConv
        }
        let prefixes = [
            "private-chat.conversation.",
            "chat.conversation.",
            "private-messenger.conversation.",
            "messenger.conversation."
        ]
        for prefix in prefixes where channel.hasPrefix(prefix) {
            return String(channel.dropFirst(prefix.count))
        }
        return ""
    }

    private func saveScheduledMessagesToDefaults() {
        if let encoded = try? JSONEncoder().encode(scheduledMessages) {
            defaults.set(encoded, forKey: CacheKey.scheduledMessages)
        }
    }

    private static func readScheduledMessages(from defaults: UserDefaults) -> [PartnerScheduledMessageItem] {
        guard let data = defaults.data(forKey: CacheKey.scheduledMessages),
              let items = try? JSONDecoder().decode([PartnerScheduledMessageItem].self, from: data) else {
            return []
        }
        return items
    }

    // MARK: - Message Context Actions (React, Star, Forward, Edit, Delete)

    func reactToMessage(_ message: MessengerMessage, emoji: String, in conversation: MessengerConversation) async {
        guard isAuthenticated else {
            showAuthSheet = true
            return
        }
        guard !message.id.hasPrefix("local-") else { return }

        let prevList = messagesByConversation[conversation.id]
        if var list = prevList, let idx = list.firstIndex(where: { $0.id == message.id }) {
            var reactions = list[idx].reactions
            if let rIdx = reactions.firstIndex(where: { $0.emoji == emoji }) {
                if reactions[rIdx].reactedByMe {
                    if reactions[rIdx].count <= 1 {
                        reactions.remove(at: rIdx)
                    } else {
                        reactions[rIdx].count -= 1
                        reactions[rIdx].reactedByMe = false
                    }
                } else {
                    reactions[rIdx].count += 1
                    reactions[rIdx].reactedByMe = true
                }
            } else {
                reactions.append(PartnerMessageReaction(emoji: emoji, count: 1, reactedByMe: true))
            }
            list[idx].reactions = reactions
            messagesByConversation[conversation.id] = list
        }

        do {
            _ = try await api.reactToMessage(messageRef: message.effectiveMessageRef, emoji: emoji)
            PartnerHaptics.lightImpact()
        } catch {
            if let prevList { messagesByConversation[conversation.id] = prevList }
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func toggleStarMessage(_ message: MessengerMessage, in conversationId: String) async {
        guard isAuthenticated else {
            showAuthSheet = true
            return
        }
        guard !message.id.hasPrefix("local-") else { return }

        let prevList = messagesByConversation[conversationId]
        let nextStarred = !message.isStarred
        if var list = prevList, let idx = list.firstIndex(where: { $0.id == message.id }) {
            list[idx].isStarred = nextStarred
            messagesByConversation[conversationId] = list
        }
        if !nextStarred {
            starredMessages.removeAll { $0.id == message.id }
        }

        do {
            _ = try await api.toggleStarMessage(messageRef: message.effectiveMessageRef)
            PartnerHaptics.success()
            showBanner(nextStarred ? "Message starred." : "Removed from Starred Messages.")
        } catch {
            if let prevList { messagesByConversation[conversationId] = prevList }
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func forwardMessage(_ message: MessengerMessage, to targetConversation: MessengerConversation) async {
        guard isAuthenticated else {
            showAuthSheet = true
            return
        }
        let bodyText = message.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bodyText.isEmpty else {
            showBanner("Only text/caption messages can be forwarded directly.", isError: true)
            return
        }
        await sendChatMessage(in: targetConversation, text: "↪️ Forwarded:\n\(bodyText)", replyTo: nil)
        PartnerHaptics.success()
        showBanner("Forwarded to \(targetConversation.peerName).")
    }

    func editMessage(_ message: MessengerMessage, newBody: String, in conversation: MessengerConversation) async {
        guard isAuthenticated else {
            showAuthSheet = true
            return
        }
        let clean = newBody.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean != message.body else { return }

        let prevList = messagesByConversation[conversation.id]
        if var list = prevList, let idx = list.firstIndex(where: { $0.id == message.id }) {
            list[idx].body = clean
            list[idx].isEdited = true
            messagesByConversation[conversation.id] = list
        }

        do {
            let env = try await api.editMessage(messageRef: message.effectiveMessageRef, newBody: clean)
            if var list = messagesByConversation[conversation.id], let idx = list.firstIndex(where: { $0.id == message.id }) {
                var updated = env.message
                updated.isMine = true
                if updated.body.isEmpty { updated.body = clean }
                updated.isEdited = true
                list[idx] = updated
                messagesByConversation[conversation.id] = list
            }
            PartnerHaptics.success()
            showBanner("Message updated.")
        } catch {
            if let prevList { messagesByConversation[conversation.id] = prevList }
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func deleteMessage(_ message: MessengerMessage, in conversation: MessengerConversation) async {
        guard isAuthenticated else {
            showAuthSheet = true
            return
        }
        if message.id.hasPrefix("local-") {
            messagesByConversation[conversation.id]?.removeAll { $0.id == message.id }
            return
        }
        let prevList = messagesByConversation[conversation.id]
        messagesByConversation[conversation.id]?.removeAll { $0.id == message.id }

        do {
            _ = try await api.deleteMessage(messageRef: message.effectiveMessageRef)
            PartnerHaptics.success()
            showBanner("Message deleted.")
        } catch {
            if let prevList { messagesByConversation[conversation.id] = prevList }
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    // MARK: - 3. Link Studio & Funnel Analytics Methods

    func generateTrackingLink() async {
        guard isAuthenticated else {
            showAuthSheet = true
            showBanner("Sign in for free to bind tracking links to your wallet.", isError: false)
            return
        }

        let cleanedSubId = subIdInput
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "_")
            .lowercased()
        let cleanedPromo = customPromoCodeInput
            .uppercased()
            .filter { $0.isLetter || $0.isNumber }

        if !cleanedPromo.isEmpty && cleanedPromo.count < 4 {
            showBanner("Custom promo code must be at least 4 characters (e.g. ZOYA15).", isError: true)
            return
        }

        isGeneratingLink = true
        defer { isGeneratingLink = false }

        let matchedOffer = offers.first(where: { $0.offerRef == selectedOfferId || $0.id == selectedOfferId })
        let effectiveRef = selectedOfferId.isEmpty ? nil : selectedOfferId
        let effectiveProjectSlug = matchedOffer?.projectSlug
            ?? (selectedProjectSlug.isEmpty ? "lipslay-beauty-spa" : selectedProjectSlug)

        let request = GenerateLinkRequest(
            offerRef: effectiveRef,
            offerId: effectiveRef,
            projectSlug: effectiveProjectSlug,
            subId: cleanedSubId.isEmpty ? "ios_creator" : cleanedSubId,
            customPromoCode: cleanedPromo.isEmpty ? nil : cleanedPromo
        )

        do {
            let response = try await api.generateLink(request)
            var createdLink = response.link
            if let matchedOffer, createdLink.offerTitle == "Lipslay Partner Offer" {
                createdLink.offerTitle = matchedOffer.title
            }
            self.latestGeneratedLink = createdLink
            mergeAndPersistSavedLinks([createdLink] + response.savedLinks)
            UIPasteboard.general.string = createdLink.shortUrl
            showBanner("Link generated & copied: \(createdLink.shortUrl)")
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func selectAnalyticsPeriod(_ period: AnalyticsPeriod) {
        guard analyticsPeriod != period else { return }
        PartnerHaptics.lightImpact()
        analyticsPeriod = period
        Task { await loadAnalytics(period: period) }
    }

    func loadAnalytics(period: AnalyticsPeriod? = nil) async {
        guard isAuthenticated else { return }
        if let period {
            analyticsPeriod = period
        }

        isLoadingAnalytics = true
        defer { isLoadingAnalytics = false }

        do {
            let result = try await api.fetchAnalytics(period: analyticsPeriod)
            self.analytics = result
            if !result.savedLinks.isEmpty {
                mergeAndPersistSavedLinks(result.savedLinks)
            }
            if latestGeneratedLink == nil, let first = savedLinksHistory.first {
                self.latestGeneratedLink = first
            }
        } catch {
            handlePotentialUnauthorized(error)
        }
    }

    private func mergeAndPersistSavedLinks(_ incoming: [GeneratedPartnerLink]) {
        var seenKeys = Set<String>()
        var merged: [GeneratedPartnerLink] = []

        for item in (incoming + savedLinksHistory) {
            let dedupKey = "\(item.shortUrl.lowercased())|\(item.subId.lowercased())|\(item.promoCode ?? "")"
            guard !item.shortUrl.isEmpty, !seenKeys.contains(dedupKey) else { continue }
            seenKeys.insert(dedupKey)
            merged.append(item)
            if merged.count >= 25 { break }
        }

        self.savedLinksHistory = merged
        self.analytics.savedLinks = merged
        if let encoded = try? JSONEncoder().encode(merged) {
            defaults.set(encoded, forKey: CacheKey.savedLinks)
        }
    }

    // MARK: - 3B. Creator Campaign Studio (`Campaigns`) Methods

    func loadCreatorCampaigns() async {
        isLoadingCreatorCampaigns = true
        defer { isLoadingCreatorCampaigns = false }

        do {
            let response = try await api.fetchCreatorCampaigns()
            let deduplicated = CreatorCampaign.deduplicate(response.campaigns)
            if !deduplicated.isEmpty {
                self.creatorCampaigns = deduplicated
                Self.saveCachedCreatorCampaigns(deduplicated, to: defaults)
            } else if let cached = Self.readCachedCreatorCampaigns(from: defaults), !cached.isEmpty {
                self.creatorCampaigns = CreatorCampaign.deduplicate(cached)
            } else if creatorCampaigns.isEmpty {
                self.creatorCampaigns = CreatorCampaign.deduplicate(Self.curatedCreatorCampaigns)
            }
        } catch {
            handlePotentialUnauthorized(error)
            if let cached = Self.readCachedCreatorCampaigns(from: defaults), !cached.isEmpty {
                self.creatorCampaigns = CreatorCampaign.deduplicate(cached)
            } else if creatorCampaigns.isEmpty {
                self.creatorCampaigns = CreatorCampaign.deduplicate(Self.curatedCreatorCampaigns)
            }
        }

        ensureDefaultCreatorCampaignSelection()
    }

    func loadCreatorPosts() async {
        guard isAuthenticated else { return }
        isLoadingCreatorPosts = true
        defer { isLoadingCreatorPosts = false }

        do {
            let response = try await api.fetchCreatorPosts()
            self.creatorPosts = CreatorPost.deduplicate(response.posts)
            self.creatorPostSummary = response.summary
        } catch {
            handlePotentialUnauthorized(error)
        }
    }

    private func ensureDefaultCreatorCampaignSelection() {
        guard let first = creatorCampaigns.first else { return }
        if selectedCreatorCampaignId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            selectedCreatorCampaignId = first.id
        }
        if selectedCreatorOfferId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let matched = creatorCampaigns.first(where: { $0.id == selectedCreatorCampaignId }) {
                selectedCreatorOfferId = matched.offerId
            } else {
                selectedCreatorOfferId = first.offerId
            }
        }
        if postCaptionInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let active = creatorCampaigns.first(where: { $0.id == selectedCreatorCampaignId }) ?? first
            postCaptionInput = "\(active.requiredTag) \(active.requiredHashtags)"
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    func prefillPostSubmission(from campaign: CreatorCampaign) {
        selectedCreatorCampaignId = campaign.id
        selectedCreatorOfferId = campaign.offerId
        let allowed = campaign.normalizedPlatforms
        if !allowed.contains(postPlatformInput), let firstPlatform = allowed.first {
            postPlatformInput = firstPlatform
        }
        postCaptionInput = "\(campaign.requiredTag) \(campaign.requiredHashtags)"
            .trimmingCharacters(in: .whitespacesAndNewlines)
        PartnerHaptics.lightImpact()
    }

    func openOfferInPostAndEarn(_ offer: MarketplaceOffer) {
        if let matchedCampaign = creatorCampaigns.first(where: { camp in
            camp.offerId.caseInsensitiveCompare(offer.offerRef) == .orderedSame
                || camp.offerId.caseInsensitiveCompare(offer.id) == .orderedSame
                || camp.offerId.caseInsensitiveCompare(offer.projectSlug) == .orderedSame
                || camp.id.caseInsensitiveCompare(offer.offerRef) == .orderedSame
        }) {
            prefillPostSubmission(from: matchedCampaign)
        } else {
            selectedCreatorCampaignId = offer.offerRef
            selectedCreatorOfferId = offer.offerRef
            postCaptionInput = "@lipslay.ae \(offer.hashtags)"
                .trimmingCharacters(in: .whitespacesAndNewlines)
            PartnerHaptics.lightImpact()
        }

        openStudioTool(.postAndEarn)
    }

    func isValidHttpsSocialUrl(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              let host = components.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              host.contains("."),
              host.count >= 4 else {
            return false
        }
        return true
    }

    func submitSocialPost() async -> Bool {
        guard isAuthenticated else {
            showAuthSheet = true
            showBanner("Sign in for free to submit your social post & verify campaign milestones.", isError: false)
            return false
        }

        let cleanUrl = postUrlInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidHttpsSocialUrl(cleanUrl) else {
            showBanner("Please enter a valid https:// post URL (TikTok, Instagram, YouTube, etc.).", isError: true)
            return false
        }

        let matchedCampaign = creatorCampaigns.first(where: { $0.id == selectedCreatorCampaignId })
        let effectiveCampaignId: String = {
            if let matchedCampaign { return matchedCampaign.id }
            let trimmed = selectedCreatorCampaignId.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
            return creatorCampaigns.first?.id ?? "camp:lipslay-beauty-spa"
        }()

        let effectiveOfferId: String = {
            if let matchedCampaign { return matchedCampaign.offerId }
            let trimmed = selectedCreatorOfferId.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
            return effectiveCampaignId
        }()

        let rawCaption = postCaptionInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveCaption = rawCaption.isEmpty
            ? "\(matchedCampaign?.requiredTag ?? "@lipslay.ae") \(matchedCampaign?.requiredHashtags ?? "#LipslayUAE #LipslayPartner")"
            : rawCaption

        isSubmittingCreatorPost = true
        defer { isSubmittingCreatorPost = false }

        do {
            let request = SubmitCreatorPostRequest(
                campaignId: effectiveCampaignId,
                offerId: effectiveOfferId,
                platform: postPlatformInput.rawValue,
                postUrl: cleanUrl,
                caption: effectiveCaption
            )
            let response = try await api.submitCreatorPost(request)
            if let submittedPost = response.post {
                self.creatorPosts = CreatorPost.deduplicate([submittedPost] + self.creatorPosts)
            }
            if let updatedSummary = response.summary {
                self.creatorPostSummary = updatedSummary
            }
            self.postUrlInput = ""
            showBanner(response.message)
            await loadCreatorPosts()
            await loadWalletSummary()
            return true
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
            return false
        }
    }

    // MARK: - 3C. 1-Click Social Linking & Auto-Post Methods (`SocialAutoPostView`)

    func openContextualHelp(context: String) {
        contextualHelpTopic = context
        PartnerHaptics.lightImpact()
        showContextualHelpSheet = true
    }

    func openOfferInInstantAutoPost(_ offer: MarketplaceOffer) {
        instantSelectedOfferRef = offer.offerRef
        openStudioTool(.autoPost)
        Task {
            _ = await generateInstantSocialPost(offer: offer)
        }
    }

    func loadSocialAutoPost() async {
        isLoadingSocialAutoPost = true
        defer { isLoadingSocialAutoPost = false }

        do {
            let response = try await api.fetchSocialAutoPost()
            self.socialAccounts = Self.mergeSocialAccountsWithDefaults(response.accounts)
            self.autoPostQueue = response.queue
            if !response.winningRadar.isEmpty {
                self.winningRadar = response.winningRadar
            } else if winningRadar.isEmpty {
                self.winningRadar = Self.curatedWinningRadar
            }
            refreshAcademyChecklistState()
        } catch {
            handlePotentialUnauthorized(error)
            if socialAccounts.isEmpty {
                self.socialAccounts = Self.defaultSocialAccounts()
            }
            if winningRadar.isEmpty {
                self.winningRadar = Self.curatedWinningRadar
            }
        }
    }

    func requestSocialOAuthUrl(for platform: AutoPostPlatform) async -> URL? {
        guard isAuthenticated else {
            showAuthSheet = true
            showBanner("Sign in for free to link your \(platform.shortName) Creator account.", isError: false)
            return nil
        }

        isConnectingSocialPlatform = platform.rawValue
        defer { isConnectingSocialPlatform = nil }

        do {
            let response = try await api.fetchSocialOAuthUrl(platform: platform.rawValue)
            if response.oauthAppConfigured,
               !response.oauthUrl.isEmpty,
               !SocialOAuthUrlResponse.isPlaceholderOrUnconfiguredUrl(response.oauthUrl),
               let validUrl = URL(string: response.oauthUrl),
               validUrl.scheme?.lowercased() == "https" {
                return validUrl
            }
            showBanner(
                "Enter your \(platform.shortName) @handle in Quick-Connect below, or tap Gear 1 for 1-Tap Native Share!",
                isError: false
            )
            return nil
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(
                "Enter your \(platform.shortName) @handle in Quick-Connect below, or tap Gear 1 for 1-Tap Native Share!",
                isError: false
            )
            return nil
        }
    }

    func quickConnectSocialAccount(
        platform: AutoPostPlatform,
        handle: String,
        accountType: String = "creator",
        autopilotEnabled: Bool = false,
        approvalMode: AutoPostApprovalMode = .oneTapApprove,
        postsPerDay: Int = 1,
        preferredCategories: [String] = ["beauty_spa", "experts"],
        commentDmEnabled: Bool = true,
        commentDmKeyword: String = "LINK"
    ) async -> Bool {
        guard isAuthenticated else {
            showAuthSheet = true
            showBanner("Sign in free to link your \(platform.shortName) handle.", isError: false)
            return false
        }

        let cleanHandle = handle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanHandle.replacingOccurrences(of: "@", with: "").count >= 2 else {
            showBanner("Please enter your \(platform.shortName) @handle.", isError: true)
            return false
        }

        let normalizedHandle = cleanHandle.hasPrefix("@") ? cleanHandle : "@\(cleanHandle)"
        let clampedPosts = min(2, max(1, postsPerDay))
        let cleanKeyword = commentDmKeyword.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

        isConnectingSocialPlatform = platform.rawValue
        defer { isConnectingSocialPlatform = nil }

        let payload = ConnectSocialAccountRequest(
            platform: platform.rawValue,
            handle: normalizedHandle,
            accountType: accountType,
            autopilotEnabled: autopilotEnabled,
            approvalMode: approvalMode.rawValue,
            postsPerDay: clampedPosts,
            preferredCategories: preferredCategories.isEmpty ? ["beauty_spa"] : preferredCategories,
            commentDmEnabled: commentDmEnabled,
            commentDmKeyword: cleanKeyword.isEmpty ? "LINK" : cleanKeyword
        )

        do {
            let response = try await api.connectSocialAccount(payload)
            if let updated = response.account {
                upsertSocialAccount(updated)
            } else {
                upsertSocialAccount(
                    ConnectedSocialAccount(
                        id: "social:\(platform.rawValue)",
                        platform: platform.rawValue,
                        handle: normalizedHandle,
                        accountType: accountType,
                        isConnected: true,
                        autopilotEnabled: autopilotEnabled,
                        approvalMode: approvalMode.rawValue,
                        postsPerDay: clampedPosts,
                        preferredCategories: preferredCategories,
                        commentDmEnabled: commentDmEnabled,
                        commentDmKeyword: cleanKeyword.isEmpty ? "LINK" : cleanKeyword
                    )
                )
            }
            refreshAcademyChecklistState()
            showBanner(response.message)
            return true
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
            return false
        }
    }

    func saveSocialAccountSettings(_ account: ConnectedSocialAccount) async {
        guard isAuthenticated else {
            showAuthSheet = true
            return
        }

        let payload = SocialAccountSettingsRequest(
            handle: account.normalizedHandle,
            accountType: account.accountType,
            autopilotEnabled: account.autopilotEnabled,
            approvalMode: account.approvalMode,
            postsPerDay: min(2, max(1, account.postsPerDay)),
            preferredCategories: account.preferredCategories.isEmpty ? ["beauty_spa"] : account.preferredCategories,
            commentDmEnabled: account.commentDmEnabled,
            commentDmKeyword: account.commentDmKeyword.isEmpty ? "LINK" : account.commentDmKeyword.uppercased()
        )

        do {
            let response = try await api.updateSocialAccountSettings(accountId: account.id, payload: payload)
            if let serverAcc = response.account {
                upsertSocialAccount(serverAcc)
            } else {
                upsertSocialAccount(account)
            }
            showBanner(response.message)
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func disconnectSocialAccount(_ account: ConnectedSocialAccount) async {
        guard isAuthenticated else { return }

        do {
            let response = try await api.disconnectSocialAccount(accountId: account.id)
            let resetAcc = ConnectedSocialAccount(
                id: "social:\(account.platformEnum.rawValue)",
                platform: account.platformEnum.rawValue,
                isConnected: false
            )
            upsertSocialAccount(resetAcc)
            refreshAcademyChecklistState()
            showBanner(response.message)
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    private func upsertSocialAccount(_ updated: ConnectedSocialAccount) {
        if let idx = socialAccounts.firstIndex(where: { $0.platformEnum == updated.platformEnum }) {
            socialAccounts[idx] = updated
        } else {
            socialAccounts.append(updated)
        }
    }

    func generateInstantSocialPost(
        offer: MarketplaceOffer? = nil,
        platform: AutoPostPlatform? = nil,
        language: CreatorContentLanguage? = nil,
        publishMode: String = "instant"
    ) async -> AutoPostQueueItem? {
        let targetPlatform = platform ?? instantSelectedPlatform
        let targetLang = language ?? instantSelectedLanguage
        instantSelectedPlatform = targetPlatform
        instantSelectedLanguage = targetLang

        guard let resolvedOffer = offer
            ?? offers.first(where: { $0.offerRef == instantSelectedOfferRef || $0.id == instantSelectedOfferRef })
            ?? offers.first
            ?? Self.curatedStarterCatalog.first else {
            return nil
        }

        instantSelectedOfferRef = resolvedOffer.offerRef

        isGeneratingInstantPost = true
        defer { isGeneratingInstantPost = false }

        let activePromo = namedPromoCodes.first?.code
            ?? PartnerURLNormalizer.cleanNonNullString(currentUser?.partnerCode)
            ?? PartnerURLNormalizer.cleanNonNullString(resolvedOffer.defaultPromoCode)
            ?? "PARTNER"

        if isAuthenticated {
            do {
                let request = GenerateAutoPostRequest(
                    projectId: resolvedOffer.projectSlug,
                    expertOfferId: resolvedOffer.offerRef,
                    platform: targetPlatform.rawValue,
                    language: targetLang.rawValue,
                    publishMode: publishMode
                )
                let response = try await api.generateAutoPost(request)
                let created = response.item
                self.latestInstantAutoPost = created
                if publishMode != "instant" {
                    self.autoPostQueue = [created] + self.autoPostQueue.filter { $0.id != created.id }
                }
                UIPasteboard.general.string = created.fullCopyText
                refreshAcademyChecklistState()
                showBanner("Copied Hook + Caption + #ad Link for \(targetPlatform.shortName)!")
                return created
            } catch {
                handlePotentialUnauthorized(error)
                if handlePotentialQuotaExceeded(error) {
                    return nil
                }
                // Fall back to deterministic localized generator below so Gear 1 never blocks the creator
            }
        }

        let fallbackItem = Self.composeLocalizedInstantPost(
            offer: resolvedOffer,
            platform: targetPlatform,
            language: targetLang,
            promoCode: activePromo,
            publishMode: publishMode
        )
        self.latestInstantAutoPost = fallbackItem
        if publishMode != "instant" {
            self.autoPostQueue = [fallbackItem] + self.autoPostQueue.filter { $0.id != fallbackItem.id }
        }
        UIPasteboard.general.string = fallbackItem.fullCopyText
        refreshAcademyChecklistState()
        showBanner("Copied \(targetLang.shortBadge) Hook + Caption + #ad Link! Ready to paste & post.")
        return fallbackItem
    }

    func performAutoPostQueueAction(item: AutoPostQueueItem, action: String) async {
        if action == "post_now" || action == "mark_shared" {
            UIPasteboard.general.string = item.fullCopyText
        }

        if isAuthenticated {
            do {
                let response = try await api.performAutoPostAction(autopostId: item.id, action: action)
                if let updated = response.item {
                    if let idx = autoPostQueue.firstIndex(where: { $0.id == item.id }) {
                        autoPostQueue[idx] = updated
                    }
                } else {
                    applyLocalQueueStatus(itemId: item.id, action: action)
                }
                showBanner(response.message)
                if action == "post_now" {
                    launchSocialAppDeepLink(for: item.platformEnum, shareText: item.fullCopyText)
                }
                return
            } catch {
                handlePotentialUnauthorized(error)
                if handlePotentialQuotaExceeded(error) {
                    return
                }
            }
        }

        applyLocalQueueStatus(itemId: item.id, action: action)
        if action == "post_now" {
            launchSocialAppDeepLink(for: item.platformEnum, shareText: item.fullCopyText)
        } else {
            showBanner("Updated queue item: \(action.replacingOccurrences(of: "_", with: " ").capitalized)")
        }
    }

    private func applyLocalQueueStatus(itemId: String, action: String) {
        guard let idx = autoPostQueue.firstIndex(where: { $0.id == itemId }) else { return }
        switch action {
        case "approve":
            autoPostQueue[idx].status = "approved"
        case "post_now", "mark_shared":
            autoPostQueue[idx].status = "posted"
        case "skip":
            autoPostQueue.remove(at: idx)
        default:
            break
        }
    }

    func launchSocialAppDeepLink(for platform: AutoPostPlatform, shareText: String) {
        UIPasteboard.general.string = shareText
        PartnerHaptics.lightImpact()

        let encoded = shareText.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        for rawCandidate in platform.deepLinkCandidates(encodedShareText: encoded) {
            if let candidateURL = URL(string: rawCandidate), UIApplication.shared.canOpenURL(candidateURL) {
                UIApplication.shared.open(candidateURL)
                showBanner("Caption & #ad link copied — paste in \(platform.shortName)!")
                return
            }
        }

        if let webURL = URL(string: platform.webFallbackUrl(encodedShareText: encoded)) {
            UIApplication.shared.open(webURL)
            showBanner("Caption & #ad link copied — opening \(platform.shortName)!")
        }
    }

    // MARK: - 3D. 12-Tool Creator Marketing Arsenal Methods (`Toolkit`)

    func loadCreatorToolkit() async {
        isLoadingToolkit = true
        defer { isLoadingToolkit = false }

        do {
            let response = try await api.fetchCreatorToolkit()
            self.toolkitStandeeInfo = response.qrStandee
            if !response.bioProfile.handle.isEmpty || !response.bioProfile.displayName.isEmpty {
                self.bioProfile = response.bioProfile
            } else if let user = currentUser, bioProfile.handle.isEmpty {
                let fallbackHandle = Self.preSaveBioHandleFallback(for: user)
                self.bioProfile.displayName = user.name
                self.bioProfile.handle = fallbackHandle
                self.bioProfile.publicUrl = "https://lipslay.ae/partner-hub/u/\(fallbackHandle)"
            }
            self.namedPromoCodes = response.promoCodes
            if !response.recentScripts.isEmpty {
                self.aiGeneratedScripts = response.recentScripts
            }
            if !response.arsenalTools.isEmpty {
                self.arsenalTools = response.arsenalTools
            } else if arsenalTools.isEmpty {
                self.arsenalTools = Self.curatedArsenalTools
            }
            refreshAcademyChecklistState()
        } catch {
            handlePotentialUnauthorized(error)
            if arsenalTools.isEmpty {
                self.arsenalTools = Self.curatedArsenalTools
            }
        }
    }

    func saveBioShopProfile(
        handle: String,
        displayName: String,
        headline: String,
        bioText: String,
        theme: String,
        whatsappCtaEnabled: Bool
    ) async -> Bool {
        guard isAuthenticated else {
            showAuthSheet = true
            showBanner("Sign in free to publish your @handle Link-in-Bio Mini-Shop.", isError: false)
            return false
        }

        let cleanSlug = handle
            .replacingOccurrences(of: "@", with: "")
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        guard cleanSlug.count >= 2 else {
            showBanner("Please choose a @handle with at least 2 characters.", isError: true)
            return false
        }

        isSavingBioProfile = true
        defer { isSavingBioProfile = false }

        let payload = SaveBioProfileRequest(
            handle: cleanSlug,
            displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? (currentUser?.name ?? cleanSlug.capitalized)
                : displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            headline: headline.trimmingCharacters(in: .whitespacesAndNewlines),
            bioText: bioText.trimmingCharacters(in: .whitespacesAndNewlines),
            theme: theme,
            whatsappCtaEnabled: whatsappCtaEnabled
        )

        do {
            let response = try await api.saveBioProfile(payload)
            if let updated = response.bioProfile {
                self.bioProfile = updated
            } else {
                self.bioProfile = BioShopProfile(
                    handle: cleanSlug,
                    displayName: payload.displayName,
                    headline: payload.headline,
                    bioText: payload.bioText,
                    theme: payload.theme,
                    whatsappCtaEnabled: payload.whatsappCtaEnabled,
                    publicUrl: "https://lipslay.ae/partner-hub/u/\(cleanSlug)"
                )
            }
            UIPasteboard.general.string = self.bioProfile.resolvedBioShopUrl
            refreshAcademyChecklistState()
            showBanner("\(response.message) Copied: \(self.bioProfile.resolvedBioShopUrl)")
            return true
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
            return false
        }
    }

    func createPromoCode(_ rawCode: String) async -> Bool {
        guard isAuthenticated else {
            showAuthSheet = true
            showBanner("Sign in free to claim your custom Named Promo Code (e.g. ZOYA15).", isError: false)
            return false
        }

        let cleaned = rawCode
            .uppercased()
            .filter { $0.isLetter || $0.isNumber }

        guard cleaned.count >= 4 else {
            showBanner("Promo code must be at least 4 letters/numbers (e.g. ZOYA15).", isError: true)
            return false
        }

        isCreatingPromoCode = true
        defer { isCreatingPromoCode = false }

        do {
            let response = try await api.createNamedPromoCode(code: cleaned)
            let createdItem = response.promoCode ?? NamedPromoCodeItem(code: cleaned)
            self.namedPromoCodes = [createdItem] + self.namedPromoCodes.filter { $0.code != createdItem.code }
            self.customPromoCodeInput = createdItem.code
            UIPasteboard.general.string = createdItem.code
            showBanner("\(response.message) Copied code: \(createdItem.code)")
            return true
        } catch {
            handlePotentialUnauthorized(error)
            if handlePotentialQuotaExceeded(error) {
                return false
            }
            showBanner(error.localizedDescription, isError: true)
            return false
        }
    }

    func generateViralScript(
        topic: String,
        platform: AutoPostPlatform,
        language: CreatorContentLanguage
    ) async -> AiViralScriptResult {
        let cleanTopic = topic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Dubai At-Home Salon & Bridal Glam"
            : topic.trimmingCharacters(in: .whitespacesAndNewlines)

        isGeneratingAiScript = true
        defer { isGeneratingAiScript = false }

        if isAuthenticated {
            do {
                let request = GenerateAiScriptRequest(
                    topic: cleanTopic,
                    platform: platform.rawValue,
                    language: language.rawValue
                )
                let response = try await api.generateAiViralScript(request)
                self.aiGeneratedScripts = [response.script] + self.aiGeneratedScripts.prefix(9)
                showBanner(response.message)
                return response.script
            } catch {
                handlePotentialUnauthorized(error)
                if handlePotentialQuotaExceeded(error) {
                    return Self.composeLocalizedViralScript(
                        topic: cleanTopic,
                        platform: platform,
                        language: language,
                        partnerCode: currentUser?.partnerCode ?? "PARTNER"
                    )
                }
            }
        }

        let localScript = Self.composeLocalizedViralScript(
            topic: cleanTopic,
            platform: platform,
            language: language,
            partnerCode: currentUser?.partnerCode ?? "PARTNER"
        )
        self.aiGeneratedScripts = [localScript] + self.aiGeneratedScripts.prefix(9)
        showBanner("Generated \(language.shortBadge) Viral Hook & Faceless Reel Script!")
        return localScript
    }

    // MARK: - 3E. 5-Layer Creator Academy & 24/7 AI Coach Methods (`Academy`)

    func setAcademyLanguage(_ lang: CreatorContentLanguage) {
        guard academyLanguage != lang else { return }
        PartnerHaptics.lightImpact()
        academyLanguage = lang
        defaults.set(lang.rawValue, forKey: CacheKey.academyLanguage)

        let savedLessons = defaults.stringArray(forKey: CacheKey.completedLessons) ?? academyData.completedLessonIds
        let savedCert = defaults.bool(forKey: CacheKey.certifiedCreator) || academyData.isCertifiedCreator
        academyData = Self.curatedAcademyContent(
            for: lang,
            completedLessonIds: savedLessons,
            isCertified: savedCert,
            hasConnectedSocial: socialAccounts.contains(where: \.isConnected),
            hasBioHandle: !bioProfile.handle.isEmpty
        )
        aiCoachMessages = [
            AiCoachChatTurn(
                isUser: false,
                message: Self.welcomeCoachPrompt(for: lang),
                suggestedPrompts: Self.defaultCoachSuggestions(for: lang)
            )
        ]

        Task {
            await loadCreatorAcademy(language: lang)
        }
    }

    func loadCreatorAcademy(language: CreatorContentLanguage? = nil) async {
        let activeLang = language ?? academyLanguage
        isLoadingAcademy = true
        defer { isLoadingAcademy = false }

        let localLessons = defaults.stringArray(forKey: CacheKey.completedLessons) ?? []
        let localCert = defaults.bool(forKey: CacheKey.certifiedCreator)
        let fallback = Self.curatedAcademyContent(
            for: activeLang,
            completedLessonIds: localLessons,
            isCertified: localCert,
            hasConnectedSocial: socialAccounts.contains(where: \.isConnected),
            hasBioHandle: !bioProfile.handle.isEmpty
        )

        do {
            let server = try await api.fetchCreatorAcademy(language: activeLang.rawValue)
            let mergedCompleted = Array(Set(localLessons + server.completedLessonIds))
            let mergedCert = localCert || server.isCertifiedCreator
            defaults.set(mergedCompleted, forKey: CacheKey.completedLessons)
            defaults.set(mergedCert, forKey: CacheKey.certifiedCreator)

            var merged = server
            if merged.checklist.isEmpty { merged.checklist = fallback.checklist }
            if merged.lessons.isEmpty { merged.lessons = fallback.lessons }
            if merged.quizQuestions.isEmpty { merged.quizQuestions = fallback.quizQuestions }
            if merged.playbooks.isEmpty { merged.playbooks = fallback.playbooks }
            if merged.igTroubleshooterSteps.isEmpty { merged.igTroubleshooterSteps = fallback.igTroubleshooterSteps }
            merged.completedLessonIds = mergedCompleted
            merged.isCertifiedCreator = mergedCert
            for idx in merged.lessons.indices {
                if mergedCompleted.contains(merged.lessons[idx].id) {
                    merged.lessons[idx].isCompleted = true
                }
            }
            if merged.completionPct == 0 {
                merged.completionPct = Self.computeChecklistCompletionPct(
                    checklist: merged.checklist,
                    completedLessonsCount: mergedCompleted.count,
                    isCertified: mergedCert
                )
            }
            self.academyData = merged
        } catch {
            handlePotentialUnauthorized(error)
            self.academyData = fallback
        }
    }

    func completeAcademyLesson(_ lessonId: String) async {
        var updatedIds = Set(academyData.completedLessonIds)
        updatedIds.insert(lessonId)
        let idArray = Array(updatedIds)
        defaults.set(idArray, forKey: CacheKey.completedLessons)

        academyData.completedLessonIds = idArray
        for idx in academyData.lessons.indices where academyData.lessons[idx].id == lessonId {
            academyData.lessons[idx].isCompleted = true
        }
        refreshAcademyChecklistState()
        PartnerHaptics.success()

        guard isAuthenticated else {
            showBanner("Lesson completed! (\(academyData.completedLessonIds.count)/\(max(6, academyData.lessons.count)))")
            return
        }

        isSavingAcademyProgress = true
        defer { isSavingAcademyProgress = false }

        do {
            let response = try await api.saveAcademyProgress(
                SaveAcademyProgressRequest(lessonId: lessonId, quizAnswers: nil)
            )
            if let pct = response.completionPct {
                academyData.completionPct = pct
            }
            showBanner(response.message)
        } catch {
            handlePotentialUnauthorized(error)
            showBanner("Lesson marked complete!")
        }
    }

    func submitAcademyCertificationQuiz(answers: [Int]) async -> (passed: Bool, scorePct: Int) {
        let questions = academyData.quizQuestions
        var correct = 0
        for (idx, q) in questions.enumerated() where idx < answers.count {
            if answers[idx] == q.correctIndex {
                correct += 1
            }
        }
        let total = max(1, questions.count)
        let localScorePct = Int((Double(correct) / Double(total) * 100.0).rounded())
        let localPassed = correct >= max(1, total - 1) // 4/5 (80%+) passes

        if localPassed {
            academyData.isCertifiedCreator = true
            defaults.set(true, forKey: CacheKey.certifiedCreator)
            refreshAcademyChecklistState()
        }

        if isAuthenticated {
            isSavingAcademyProgress = true
            defer { isSavingAcademyProgress = false }

            do {
                let response = try await api.saveAcademyProgress(
                    SaveAcademyProgressRequest(lessonId: nil, quizAnswers: answers)
                )
                let finalPassed = response.isCertifiedCreator ?? localPassed
                let finalScore = response.scorePct ?? localScorePct
                if finalPassed {
                    academyData.isCertifiedCreator = true
                    defaults.set(true, forKey: CacheKey.certifiedCreator)
                }
                if let pct = response.completionPct {
                    academyData.completionPct = pct
                } else {
                    refreshAcademyChecklistState()
                }
                showBanner(
                    finalPassed
                        ? "✅ Certified Lipslay Creator unlocked (\(finalScore)%)!"
                        : "Scored \(finalScore)% — review highlighted tips & retry anytime!",
                    isError: !finalPassed
                )
                return (finalPassed, finalScore)
            } catch {
                handlePotentialUnauthorized(error)
            }
        }

        showBanner(
            localPassed
                ? "✅ Certified Lipslay Creator unlocked (\(localScorePct)%)!"
                : "Scored \(localScorePct)% (need 80%+). Check explanations & retry!",
            isError: !localPassed
        )
        return (localPassed, localScorePct)
    }

    func askAiCoach(question: String, screenContext: String = "academy") async {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let userTurn = AiCoachChatTurn(isUser: true, message: trimmed)
        aiCoachMessages.append(userTurn)

        isAskingAiCoach = true
        defer { isAskingAiCoach = false }

        do {
            let response = try await api.askAiMarketingCoach(
                AskAiCoachRequest(
                    question: trimmed,
                    language: academyLanguage.rawValue,
                    screenContext: screenContext
                )
            )
            let coachTurn = AiCoachChatTurn(
                isUser: false,
                message: response.reply,
                suggestedPrompts: response.suggestedPrompts.isEmpty
                    ? Self.defaultCoachSuggestions(for: academyLanguage)
                    : response.suggestedPrompts
            )
            aiCoachMessages.append(coachTurn)
            PartnerHaptics.lightImpact()
        } catch {
            handlePotentialUnauthorized(error)
            if handlePotentialQuotaExceeded(error) {
                return
            }
            let fallbackReply = Self.localAiCoachFallback(
                question: trimmed,
                language: academyLanguage,
                context: screenContext
            )
            aiCoachMessages.append(
                AiCoachChatTurn(
                    isUser: false,
                    message: fallbackReply,
                    suggestedPrompts: Self.defaultCoachSuggestions(for: academyLanguage)
                )
            )
        }
    }

    private func refreshAcademyChecklistState() {
        let hasConnected = socialAccounts.contains(where: \.isConnected)
        let hasBio = !bioProfile.handle.isEmpty || !namedPromoCodes.isEmpty
        let hasShared = latestInstantAutoPost != nil || !creatorPosts.isEmpty || !savedLinksHistory.isEmpty
        let isCert = academyData.isCertifiedCreator || defaults.bool(forKey: CacheKey.certifiedCreator)

        for idx in academyData.checklist.indices {
            switch academyData.checklist[idx].stepNumber {
            case 1: academyData.checklist[idx].isCompleted = hasConnected
            case 2: academyData.checklist[idx].isCompleted = hasBio
            case 3: academyData.checklist[idx].isCompleted = hasShared
            case 4: academyData.checklist[idx].isCompleted = isCert
            default: break
            }
        }
        academyData.completionPct = Self.computeChecklistCompletionPct(
            checklist: academyData.checklist,
            completedLessonsCount: academyData.completedLessonIds.count,
            isCertified: isCert
        )
    }

    // MARK: - 3F. ⚡ 10-Second Quick Lead Sales Methods (`50%` Half-Commission Assisted Closing)

    func openQuickLeadModal(preselectedOffer: MarketplaceOffer? = nil) {
        if let preselectedOffer {
            preselectedQuickLeadOfferRef = preselectedOffer.offerRef
        }
        PartnerHaptics.lightImpact()
        showQuickLeadSheet = true
    }

    func loadQuickLeads() async {
        guard isAuthenticated else { return }
        isLoadingQuickLeads = true
        defer { isLoadingQuickLeads = false }

        do {
            let response = try await api.fetchQuickLeads()
            self.quickLeadSummary = response.summary
            self.quickLeads = response.leads
        } catch {
            handlePotentialUnauthorized(error)
        }
    }

    func submitQuickLead(
        customerName: String,
        phone: String,
        city: String,
        category: QuickLeadServiceCategory,
        offerRef: String?,
        notes: String,
        consentConfirmed: Bool,
        rawPastedText: String?
    ) async -> Bool {
        guard isAuthenticated else {
            showAuthSheet = true
            showBanner("Sign in free to submit 10-second warm leads & earn 50% assisted Commission.", isError: false)
            return false
        }

        let cleanName = customerName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPhone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        let digitCount = cleanPhone.filter(\.isNumber).count

        guard cleanName.count >= 2 else {
            showBanner("Please enter the customer's name (at least 2 characters).", isError: true)
            return false
        }
        guard digitCount >= 7 else {
            showBanner("Please enter a valid customer mobile or WhatsApp number.", isError: true)
            return false
        }
        guard consentConfirmed else {
            showBanner("Please confirm that the customer requested a Lipslay callback or quote.", isError: true)
            return false
        }

        let cleanOfferRef = PartnerURLNormalizer.cleanNonNullString(offerRef)
        let matchedOffer = cleanOfferRef.flatMap { ref in
            offers.first { $0.offerRef.caseInsensitiveCompare(ref) == .orderedSame || $0.id.caseInsensitiveCompare(ref) == .orderedSame }
        }
        let resolvedProjectId = matchedOffer?.projectSlug ?? category.defaultProjectId
        let cleanCity = city.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (category.preferredDefaultCity ?? "Dubai")
            : city.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)

        isSubmittingQuickLead = true
        defer { isSubmittingQuickLead = false }

        let payload = SubmitQuickLeadRequest(
            customerName: cleanName,
            phone: cleanPhone,
            city: cleanCity,
            serviceCategory: category.rawValue,
            projectId: resolvedProjectId,
            expertOfferId: cleanOfferRef,
            notes: cleanNotes,
            consentConfirmed: consentConfirmed,
            rawPastedText: PartnerURLNormalizer.cleanNonNullString(rawPastedText)
        )

        let estHalfAed: Double = {
            if let matchedOffer {
                return max(8.0, matchedOffer.estimatedCreatorPayout(forOrderAmount: 350.0) * 0.50)
            }
            switch category {
            case .hamsafar: return 36.0
            case .spa, .salon: return 24.0
            case .nails, .mensSpa: return 18.0
            case .cleaningAbuDhabi: return 16.0
            case .shop: return 14.0
            }
        }()

        do {
            let response = try await api.submitQuickLead(payload)
            let insertedLead = response.lead ?? QuickLeadItem(
                customerName: cleanName,
                maskedPhone: SmartQuickLeadClipboardParser.maskPhone(cleanPhone),
                city: cleanCity,
                serviceCategory: category.rawValue,
                notes: cleanNotes,
                status: "submitted",
                stageIndex: 1,
                closerStatusLabel: "Lipslay Reception Closer Calling",
                estimatedHalfCpaAed: estHalfAed,
                earnedHalfCpaAed: 0.0,
                submittedAt: "Just now"
            )
            self.quickLeads.insert(insertedLead, at: 0)
            if let serverSummary = response.summary {
                self.quickLeadSummary = serverSummary
            } else {
                self.quickLeadSummary.totalLeads = max(self.quickLeadSummary.totalLeads + 1, self.quickLeads.count)
                self.quickLeadSummary.escrowHalfCpaAed += estHalfAed
            }
            showBanner(response.message)
            await loadQuickLeads()
            await loadWalletSummary()
            return true
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
            return false
        }
    }

    // MARK: - 3G. 💬 ManyChat-Style Viral Comment-to-DM & Live-Comment-to-DM Methods

    func loadCommentDm() async {
        isLoadingCommentDm = true
        defer { isLoadingCommentDm = false }

        do {
            let response = try await api.fetchCommentDm()
            self.commentDmRules = response.rules
            self.commentDmMatchedTotal = response.totalMatchedComments
            self.commentDmSentTotal = response.totalDmsDelivered
            self.commentDmAutoLeadsTotal = response.totalAutoQuickLeads
        } catch {
            handlePotentialUnauthorized(error)
        }
    }

    func createCommentDmRule(
        name: String,
        channel: CommentDmChannel,
        triggerScope: String = "reels_posts_and_live",
        keywordsCsv: String,
        publicReplies: [String],
        dmTemplate: String,
        followFirstGate: Bool,
        followGatePrompt: String,
        autoCaptureQuickLead: Bool,
        offerRef: String?
    ) async -> Bool {
        guard isAuthenticated else {
            showAuthSheet = true
            showBanner("Sign in free to activate your Comment-to-DM automation rule.", isError: false)
            return false
        }

        let parsedKeywords = keywordsCsv
            .split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
            .filter { !$0.isEmpty }

        guard !parsedKeywords.isEmpty else {
            showBanner("Enter at least one trigger keyword (e.g. BOOK, PRICE, LINK).", isError: true)
            return false
        }

        let cleanReplies = publicReplies
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let effectiveReplies = cleanReplies.isEmpty
            ? [
                "Just sent the verified booking link & VIP code to your DMs! ✨",
                "Check your inbox — sent you the direct Lipslay slot link! 💌",
                "Sent! Tap the link in your DMs for 48h escrow home booking ✨"
            ]
            : cleanReplies

        let code = currentUser?.partnerCode ?? "PARTNER"
        let cleanDm = dmTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveDm = (cleanDm.isEmpty
            ? "Hi! 👋 Here is the verified Lipslay home booking link: https://lipslay.ae/partner-hub/r/\(code) — or reply with your WhatsApp number & preferred time for concierge booking! #ad #LipslayPartner"
            : cleanDm.replacingOccurrences(of: "PARTNER", with: code))

        let effectiveName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "\(channel.shortName) \(parsedKeywords.first ?? "BOOK") Auto-DM"
            : name.trimmingCharacters(in: .whitespacesAndNewlines)

        let effectiveFollowPrompt = followGatePrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Follow my page first so \(channel.shortName) unlocks your VIP promo code & direct link! ✨"
            : followGatePrompt.trimmingCharacters(in: .whitespacesAndNewlines)

        let cleanOfferRef = PartnerURLNormalizer.cleanNonNullString(offerRef)

        isSavingCommentDmRule = true
        defer { isSavingCommentDmRule = false }

        let request = CreateCommentDmRuleRequest(
            name: effectiveName,
            platform: channel.rawValue,
            triggerScope: triggerScope,
            keywords: parsedKeywords,
            publicReplyVariants: effectiveReplies,
            dmMessageTemplate: effectiveDm,
            followFirstGate: followFirstGate,
            followGatePrompt: effectiveFollowPrompt,
            autoCaptureQuickLead: autoCaptureQuickLead,
            offerRef: cleanOfferRef,
            isActive: true
        )

        do {
            let response = try await api.createCommentDmRule(request)
            let created = response.rule ?? CommentDmRule(
                name: effectiveName,
                platform: channel.rawValue,
                triggerScope: triggerScope,
                keywords: parsedKeywords,
                publicReplyVariants: effectiveReplies,
                dmMessageTemplate: effectiveDm,
                followFirstGate: followFirstGate,
                followGatePrompt: effectiveFollowPrompt,
                autoCaptureQuickLead: autoCaptureQuickLead,
                offerRef: cleanOfferRef,
                isActive: true
            )
            self.commentDmRules.insert(created, at: 0)
            showBanner(response.message)
            return true
        } catch {
            handlePotentialUnauthorized(error)
            if handlePotentialQuotaExceeded(error) {
                return false
            }
            showBanner(error.localizedDescription, isError: true)
            return false
        }
    }

    func toggleCommentDmRule(_ rule: CommentDmRule) async {
        guard let idx = commentDmRules.firstIndex(where: { $0.id == rule.id }) else { return }
        commentDmRules[idx].isActive.toggle()
        let isNowActive = commentDmRules[idx].isActive
        PartnerHaptics.lightImpact()

        guard isAuthenticated else {
            showBanner(isNowActive ? "Rule enabled in preview." : "Rule paused in preview.")
            return
        }

        do {
            let response = try await api.toggleCommentDmRule(ruleId: rule.id)
            if let serverRule = response.rule,
               let latestIdx = commentDmRules.firstIndex(where: { $0.id == rule.id }) {
                commentDmRules[latestIdx] = serverRule
            }
            showBanner(response.message)
        } catch {
            handlePotentialUnauthorized(error)
        }
    }

    func deleteCommentDmRule(_ rule: CommentDmRule) async {
        commentDmRules.removeAll { $0.id == rule.id }
        PartnerHaptics.lightImpact()

        guard isAuthenticated else {
            showBanner("Removed automation rule.")
            return
        }

        do {
            let response = try await api.deleteCommentDmRule(ruleId: rule.id)
            showBanner(response.message)
        } catch {
            handlePotentialUnauthorized(error)
        }
    }

    func simulateCommentDm(
        rule: CommentDmRule?,
        commenterHandle: String,
        commentText: String
    ) async -> SimulateCommentDmResponse {
        guard let activeRule = rule ?? commentDmRules.first ?? Self.curatedStarterCommentDmRules.first else {
            return SimulateCommentDmResponse(
                matched: false,
                matchedKeyword: "NONE",
                publicReplyPreview: "Create or enable a Comment-to-DM rule first.",
                followGatePreview: nil,
                dmReplyPreview: "No active Comment-to-DM rule available.",
                autoQuickLeadPreview: nil
            )
        }
        let cleanHandle = commenterHandle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "@dubai_viewer"
            : (commenterHandle.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("@")
                ? commenterHandle.trimmingCharacters(in: .whitespacesAndNewlines)
                : "@\(commenterHandle.trimmingCharacters(in: .whitespacesAndNewlines))")
        let cleanComment = commentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "BOOK please! My WhatsApp is 050 987 6543 in Dubai"
            : commentText.trimmingCharacters(in: .whitespacesAndNewlines)

        isSimulatingCommentDm = true
        defer { isSimulatingCommentDm = false }

        if isAuthenticated {
            let payload = SimulateCommentDmRequest(
                ruleId: activeRule.id,
                commenterHandle: cleanHandle,
                commentText: cleanComment
            )
            do {
                let serverResult = try await api.simulateCommentDm(payload)
                self.latestCommentDmSimulation = serverResult
                PartnerHaptics.success()
                return serverResult
            } catch {
                handlePotentialUnauthorized(error)
                _ = handlePotentialQuotaExceeded(error)
            }
        }

        let upperComment = cleanComment.uppercased()
        let matchedKeyword = activeRule.keywords.first(where: { upperComment.contains($0.uppercased()) })
        let didMatch = matchedKeyword != nil

        let chosenPublicReply: String = {
            guard didMatch else {
                return "No public auto-reply sent (comment did not contain \(activeRule.keywords.joined(separator: ", ")))."
            }
            let variants = activeRule.publicReplyVariants.isEmpty
                ? ["Just sent the verified booking link & VIP code to your DMs! ✨"]
                : activeRule.publicReplyVariants
            let idx = abs(cleanComment.hashValue) % variants.count
            return "\(cleanHandle) \(variants[idx])"
        }()

        let followPreview: String? = (didMatch && activeRule.followFirstGate)
            ? activeRule.followGatePrompt
            : nil

        let code = currentUser?.partnerCode ?? "PARTNER"
        let dmPreview: String = didMatch
            ? activeRule.dmMessageTemplate.replacingOccurrences(of: "PARTNER", with: code)
            : "No automated DM triggered — try commenting \(activeRule.keywords.first ?? "BOOK")."

        let parsedLead = SmartQuickLeadClipboardParser.parse(cleanComment)
        let autoQuickLeadText: String? = {
            guard didMatch, activeRule.autoCaptureQuickLead, parsedLead.phone.filter(\.isNumber).count >= 7 else {
                return nil
            }
            let masked = SmartQuickLeadClipboardParser.maskPhone(parsedLead.phone)
            let detectedCity = parsedLead.city ?? "Dubai"
            let detectedCat = parsedLead.category?.label ?? "Salon"
            return "⚡ Auto-Captured 50% Quick Lead: \(cleanHandle) (\(masked) • \(detectedCity) • \(detectedCat)) -> Routed to Lipslay Reception Closer!"
        }()

        let localSim = SimulateCommentDmResponse(
            matched: didMatch,
            matchedKeyword: matchedKeyword ?? "NONE",
            publicReplyPreview: chosenPublicReply,
            followGatePreview: followPreview,
            dmReplyPreview: dmPreview,
            autoQuickLeadPreview: autoQuickLeadText
        )
        self.latestCommentDmSimulation = localSim
        PartnerHaptics.success()
        return localSim
    }

    // MARK: - 3H. 📡 Multi-Live Restreaming & Live Shopping Studio Methods

    func loadLiveStudio() async {
        isLoadingLiveStudio = true
        defer { isLoadingLiveStudio = false }

        do {
            let response = try await api.fetchLiveStudio()
            self.liveDestinations = Self.mergeLiveDestinationsWithDefaults(response.destinations)
            self.myLiveSessions = response.mySessions
            self.liveActiveStreams = response.activeStreams
            self.activeLiveSession = response.activeSession
        } catch {
            handlePotentialUnauthorized(error)
            if self.liveDestinations.isEmpty {
                self.liveDestinations = Self.defaultLiveDestinations()
            }
        }
    }

    func selectSavedLiveSession(_ session: LiveShoppingSession) {
        guard !session.isPlaceholderSession else { return }
        PartnerHaptics.lightImpact()
        self.activeLiveSession = session
    }

    // MARK: - 3I. Dedicated Affiliate Reels Feed State & Actions (`GET /api/v1/reels/feed`)

    private static let blockedReelCreatorsDefaultsKey = "lipslay.partnerhub.blocked_reel_creators.v1"
    private static let blockedReelCommentUsersDefaultsKey = "lipslay.partnerhub.blocked_reel_comment_users.v1"
    private static let hiddenReelIdsDefaultsKey = "lipslay.partnerhub.hidden_reel_ids.v1"

    @Published var affiliateReels: [AffiliateReelItem] = []
    @Published var isLoadingReelsFeed: Bool = false
    @Published var reelsFeedErrorMessage: String?
    @Published var reelCommentsById: [String: [PartnerReelCommentItem]] = [:]
    @Published var isLoadingReelComments: Bool = false
    @Published var isPostingReelComment: Bool = false
    @Published var isPublishingReel: Bool = false
    @Published var blockedReelCreatorKeys: Set<String> = Set(
        UserDefaults.standard.stringArray(forKey: "lipslay.partnerhub.blocked_reel_creators.v1") ?? []
    )
    @Published var blockedReelCommentUserKeys: Set<String> = Set(
        UserDefaults.standard.stringArray(forKey: "lipslay.partnerhub.blocked_reel_comment_users.v1") ?? []
    )
    @Published var hiddenReelIds: Set<String> = Set(
        UserDefaults.standard.stringArray(forKey: "lipslay.partnerhub.hidden_reel_ids.v1") ?? []
    )

    var visibleAffiliateReels: [AffiliateReelItem] {
        affiliateReels.filter { item in
            if hiddenReelIds.contains(item.id) { return false }
            let handleKey = item.creatorHandle.lowercased()
            if blockedReelCreatorKeys.contains(handleKey) { return false }
            if let uid = item.creatorUserId, blockedReelCreatorKeys.contains("uid:\(uid)") {
                return false
            }
            return true
        }
    }

    func affiliateReelShareUrl(for reel: AffiliateReelItem? = nil) -> String {
        let safeCode = resolvedPrimaryPromoCode
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "CREATOR10"
        return "https://lipslay.ae/partner-hub/r/\(safeCode)?sub_id=reels"
    }

    func loadAffiliateReelsFeed(forceRefresh: Bool = false) async {
        if isLoadingReelsFeed && !forceRefresh { return }
        isLoadingReelsFeed = true
        reelsFeedErrorMessage = nil
        defer { isLoadingReelsFeed = false }

        do {
            let response = try await api.fetchReelsFeed(page: 1)
            self.affiliateReels = response.reels
        } catch {
            if self.affiliateReels.isEmpty {
                self.reelsFeedErrorMessage = error.localizedDescription
            }
        }
    }

    func toggleLikeOnReel(_ reel: AffiliateReelItem) {
        guard let idx = affiliateReels.firstIndex(where: { $0.id == reel.id }) else { return }
        let prevLiked = affiliateReels[idx].isLikedByMe
        let prevLikesCount = affiliateReels[idx].likesCount
        let nextLiked = !prevLiked
        affiliateReels[idx].isLikedByMe = nextLiked
        affiliateReels[idx].likesCount = max(0, prevLikesCount + (nextLiked ? 1 : -1))

        if isAuthenticated {
            Task {
                do {
                    try await api.toggleReelLike(reelId: reel.id)
                } catch {
                    if let revertIdx = affiliateReels.firstIndex(where: { $0.id == reel.id }) {
                        affiliateReels[revertIdx].isLikedByMe = prevLiked
                        affiliateReels[revertIdx].likesCount = prevLikesCount
                    }
                    handlePotentialUnauthorized(error)
                    showBanner(error.localizedDescription, isError: true)
                }
            }
        }
    }

    func toggleSaveOnReel(_ reel: AffiliateReelItem) {
        guard let idx = affiliateReels.firstIndex(where: { $0.id == reel.id }) else { return }
        let prevSaved = affiliateReels[idx].isSavedByMe
        let prevSavesCount = affiliateReels[idx].savesCount
        let nextSaved = !prevSaved
        affiliateReels[idx].isSavedByMe = nextSaved
        affiliateReels[idx].savesCount = max(0, prevSavesCount + (nextSaved ? 1 : -1))

        if isAuthenticated {
            Task {
                do {
                    _ = try await api.toggleReelSave(reelId: reel.id)
                    showBanner(nextSaved ? "Saved Reel to bookmarks." : "Removed Reel from bookmarks.")
                } catch {
                    if let revertIdx = affiliateReels.firstIndex(where: { $0.id == reel.id }) {
                        affiliateReels[revertIdx].isSavedByMe = prevSaved
                        affiliateReels[revertIdx].savesCount = prevSavesCount
                    }
                    handlePotentialUnauthorized(error)
                    showBanner(error.localizedDescription, isError: true)
                }
            }
        } else {
            showBanner(nextSaved ? "Saved Reel to bookmarks." : "Removed Reel from bookmarks.")
        }
    }

    func toggleFollowCreator(on reel: AffiliateReelItem) {
        guard requireAuthForCreatorShare("Sign in free to follow \(reel.creatorName)!") else { return }
        guard let uid = reel.creatorUserId, uid > 0 else {
            showBanner("Creator profile cannot be followed right now (missing creator account ID).", isError: true)
            return
        }
        let targetHandle = reel.creatorHandle.lowercased()
        let prevFollowing = affiliateReels.first(where: { $0.id == reel.id })?.isFollowingCreator ?? reel.isFollowingCreator
        let nextFollowing = !prevFollowing

        for i in affiliateReels.indices {
            let sameCreatorById = affiliateReels[i].creatorUserId == uid
            let sameCreatorByHandle = affiliateReels[i].creatorHandle.lowercased() == targetHandle
            if sameCreatorById || sameCreatorByHandle {
                affiliateReels[i].isFollowingCreator = nextFollowing
            }
        }

        Task {
            do {
                _ = try await api.toggleFollowCreator(userId: uid)
                showBanner(nextFollowing ? "Following \(reel.creatorName)." : "Unfollowed \(reel.creatorName).")
            } catch {
                for i in affiliateReels.indices {
                    let sameCreatorById = (affiliateReels[i].creatorUserId == uid)
                    let sameCreatorByHandle = affiliateReels[i].creatorHandle.lowercased() == targetHandle
                    if sameCreatorById || sameCreatorByHandle {
                        affiliateReels[i].isFollowingCreator = prevFollowing
                    }
                }
                handlePotentialUnauthorized(error)
                showBanner(error.localizedDescription, isError: true)
            }
        }
    }

    func hideReelLocally(_ reel: AffiliateReelItem) {
        hiddenReelIds.insert(reel.id)
        defaults.set(Array(hiddenReelIds), forKey: Self.hiddenReelIdsDefaultsKey)
        showBanner("Hidden Reel from your feed.")
    }

    func reportOrBlockReel(_ reel: AffiliateReelItem, reason: String, blockCreator: Bool) {
        let prevHidden = hiddenReelIds
        let prevBlocked = blockedReelCreatorKeys

        hiddenReelIds.insert(reel.id)
        defaults.set(Array(hiddenReelIds), forKey: Self.hiddenReelIdsDefaultsKey)

        if blockCreator {
            blockedReelCreatorKeys.insert(reel.creatorHandle.lowercased())
            if let uid = reel.creatorUserId, uid > 0 {
                blockedReelCreatorKeys.insert("uid:\(uid)")
            }
            defaults.set(Array(blockedReelCreatorKeys), forKey: Self.blockedReelCreatorsDefaultsKey)
        }

        Task {
            do {
                try await api.reportAffiliateReel(
                    reelId: reel.id,
                    creatorUserId: reel.creatorUserId,
                    reason: reason,
                    blockCreator: blockCreator
                )
                PartnerHaptics.success()
                if blockCreator {
                    showBanner("Blocked \(reel.creatorName) and reported content to Lipslay Trust & Safety.")
                } else {
                    showBanner("Reel reported to Lipslay Trust & Safety (24h SLA).")
                }
            } catch {
                hiddenReelIds = prevHidden
                defaults.set(Array(hiddenReelIds), forKey: Self.hiddenReelIdsDefaultsKey)
                if blockCreator {
                    blockedReelCreatorKeys = prevBlocked
                    defaults.set(Array(blockedReelCreatorKeys), forKey: Self.blockedReelCreatorsDefaultsKey)
                }
                handlePotentialUnauthorized(error)
                showBanner(error.localizedDescription, isError: true)
            }
        }
    }

    // MARK: - 3J. Reels Comments, Native Reel Publish, Complimentary Appreciation & VIP Power Pass

    func isReelCommentAuthorBlocked(_ comment: PartnerReelCommentItem) -> Bool {
        if let uid = comment.userId, uid > 0 {
            let uidKey = "uid:\(uid)"
            if blockedReelCommentUserKeys.contains(uidKey) || blockedReelCreatorKeys.contains(uidKey) {
                return true
            }
        }
        let authorKey = comment.authorName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !authorKey.isEmpty && blockedReelCommentUserKeys.contains("name:\(authorKey)") {
            return true
        }
        return false
    }

    func loadReelComments(for reel: AffiliateReelItem) async {
        isLoadingReelComments = true
        defer { isLoadingReelComments = false }
        do {
            let comments = try await api.fetchReelComments(reelId: reel.id)
            reelCommentsById[reel.id] = comments.filter { !isReelCommentAuthorBlocked($0) }
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func postReelComment(for reel: AffiliateReelItem, body: String) async -> Bool {
        guard requireAuthForCreatorShare("Sign in free to comment on creator Reels!") else { return false }
        let clean = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        isPostingReelComment = true
        defer { isPostingReelComment = false }
        do {
            let posted = try await api.postReelComment(reelId: reel.id, body: clean)
            let item = posted ?? PartnerReelCommentItem(
                userId: currentUser?.id,
                authorName: resolvedCreatorDisplayName,
                authorAvatar: currentUser?.avatarUrl,
                body: clean
            )
            var current = reelCommentsById[reel.id] ?? []
            current.insert(item, at: 0)
            reelCommentsById[reel.id] = current
            if let idx = affiliateReels.firstIndex(where: { $0.id == reel.id }) {
                affiliateReels[idx].commentsCount += 1
            }
            PartnerHaptics.success()
            return true
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
            return false
        }
    }

    func reportReelComment(reel: AffiliateReelItem, comment: PartnerReelCommentItem, reason: String) async {
        guard requireAuthForCreatorShare("Sign in to submit a safety report.") else { return }
        do {
            _ = try await api.reportReelComment(
                reelId: reel.id,
                commentId: comment.id,
                reportedUserId: comment.userId,
                reason: reason
            )
            reelCommentsById[reel.id]?.removeAll { $0.id == comment.id }
            PartnerHaptics.success()
            showBanner("Comment reported to Lipslay Trust & Safety (24h SLA).")
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func blockUserFromReelComment(in reel: AffiliateReelItem, comment: PartnerReelCommentItem) async {
        guard requireAuthForCreatorShare("Sign in to block \(comment.authorName).") else { return }
        if let uid = comment.userId, let selfId = currentUser?.id, uid == selfId {
            showBanner("You cannot block yourself.", isError: true)
            return
        }
        do {
            if let uid = comment.userId, uid > 0 {
                _ = try await api.blockUser(userId: uid)
                blockedReelCreatorKeys.insert("uid:\(uid)")
                blockedReelCommentUserKeys.insert("uid:\(uid)")
                defaults.set(Array(blockedReelCreatorKeys), forKey: Self.blockedReelCreatorsDefaultsKey)
            } else {
                _ = try await api.reportReelComment(
                    reelId: reel.id,
                    commentId: comment.id,
                    reportedUserId: nil,
                    reason: "User blocked comment author under Guideline 1.2"
                )
            }
            let authorKey = comment.authorName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !authorKey.isEmpty {
                blockedReelCommentUserKeys.insert("name:\(authorKey)")
            }
            defaults.set(Array(blockedReelCommentUserKeys), forKey: Self.blockedReelCommentUsersDefaultsKey)
            for key in Array(reelCommentsById.keys) {
                reelCommentsById[key]?.removeAll { isReelCommentAuthorBlocked($0) }
            }
            PartnerHaptics.success()
            showBanner("Blocked \(comment.authorName). Their comments are now hidden.")
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func publishCreatorReel(
        fileData: Data,
        filename: String,
        mimeType: String,
        caption: String,
        promoCode: String,
        offer: MarketplaceOffer?
    ) async throws {
        guard isAuthenticated else {
            showAuthSheet = true
            throw PartnerApiError(statusCode: 401, message: "Sign in free to publish a creator Reel.")
        }
        isPublishingReel = true
        defer { isPublishingReel = false }
        _ = try await api.publishCreatorReel(
            fileData: fileData,
            filename: filename,
            mimeType: mimeType,
            caption: caption,
            promoCode: promoCode,
            offerRef: offer?.offerRef,
            serviceTitle: offer?.title
        )
        PartnerHaptics.success()
        showBanner("Reel published to Lipslay Creator Feed!")
        await loadAffiliateReelsFeed(forceRefresh: true)
    }

    func sendComplimentaryAppreciation(on reel: AffiliateReelItem, emoji: String, label: String) async {
        guard requireAuthForCreatorShare("Sign in free to send complimentary creator appreciation!") else { return }
        do {
            _ = try await api.sendComplimentaryReelAppreciation(reelId: reel.id, emoji: emoji, label: label)
            PartnerHaptics.success()
            showBanner("Sent complimentary \(emoji) appreciation to \(reel.creatorName)!")
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func loadVipLoyaltyStatus() async {
        guard isAuthenticated else { return }
        isLoadingVipLoyaltyStatus = true
        defer { isLoadingVipLoyaltyStatus = false }
        do {
            let status = try await api.fetchVipLoyaltyStatus()
            self.vipLoyaltyStatus = status
        } catch {
            handlePotentialUnauthorized(error)
        }
    }

    func saveLiveDestination(
        platform: LiveDestinationPlatform,
        isEnabled: Bool,
        rtmpServerUrl: String? = nil,
        streamKey: String? = nil,
        forceOAuth: Bool = false
    ) async {
        if platform != .lipslayLive && !isAuthenticated {
            showAuthSheet = true
            showBanner("Sign in free to connect your \(platform.label) restream destination.", isError: false)
            return
        }

        let cleanServer = PartnerURLNormalizer.cleanNonNullString(rtmpServerUrl) ?? platform.defaultRtmpServerPlaceholder
        let cleanKey = PartnerURLNormalizer.cleanNonNullString(streamKey)

        if platform.requiresCustomRtmpInput && !platform.supportsOneClickOAuth && isEnabled {
            let existingConfigured = liveDestinations.first(where: { $0.platformEnum == platform })?.isConfigured ?? false
            if !existingConfigured && (cleanKey ?? "").count < 4 {
                showBanner("Paste your \(platform.label) Stream Key first to enable RTMPS restreaming.", isError: true)
                return
            }
        }

        isUpdatingLiveStudio = true
        defer { isUpdatingLiveStudio = false }

        let maskedKey: String = {
            if let cleanKey, cleanKey.count >= 4 {
                return "••••" + String(cleanKey.suffix(4))
            }
            return liveDestinations.first(where: { $0.platformEnum == platform })?.streamKeyMasked ?? ""
        }()

        let previousDestinations = liveDestinations

        // Optimistic update
        if let idx = liveDestinations.firstIndex(where: { $0.platformEnum == platform }) {
            liveDestinations[idx].isEnabled = isEnabled
            liveDestinations[idx].isConfigured = (platform == .lipslayLive) || isEnabled || !maskedKey.isEmpty
            liveDestinations[idx].hasStreamKey = (platform == .lipslayLive) || !maskedKey.isEmpty
            liveDestinations[idx].rtmpServerUrl = cleanServer
            if !maskedKey.isEmpty {
                liveDestinations[idx].streamKeyMasked = maskedKey
            }
            liveDestinations[idx].statusLabel = isEnabled ? "Armed" : "Standby"
        }

        guard isAuthenticated else {
            showBanner("\(platform.label) \(isEnabled ? "armed" : "set to standby").")
            return
        }

        let existingDest = previousDestinations.first(where: { $0.platformEnum == platform })
        let existingNumericId = existingDest.flatMap { Int($0.id) }.flatMap { $0 > 0 ? $0 : nil }
        let shouldAutoOAuth = platform.supportsOneClickOAuth
            && isEnabled
            && (forceOAuth || ((cleanKey ?? "").isEmpty && !(existingDest?.hasStreamKey ?? false)))

        let payload = SaveLiveDestinationRequest(
            id: existingNumericId,
            platform: platform.rawValue,
            label: platform.label,
            isEnabled: isEnabled,
            rtmpServerUrl: cleanServer,
            streamKey: forceOAuth ? nil : cleanKey,
            autoFetchOAuth: shouldAutoOAuth ? true : nil
        )

        do {
            let response = try await api.saveLiveDestination(payload)
            if let serverDest = response.destination,
               let idx = liveDestinations.firstIndex(where: { $0.platformEnum == serverDest.platformEnum }) {
                liveDestinations[idx] = serverDest
            }
            showBanner(response.message)
        } catch {
            liveDestinations = previousDestinations
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func batchSaveExternalLiveDestinations(_ drafts: [LiveDestinationBatchDraft]) async {
        guard isAuthenticated else {
            showAuthSheet = true
            showBanner("Sign in free to save your 4-channel simulcast RTMPS Stream Keys.", isError: false)
            return
        }

        isUpdatingLiveStudio = true
        defer { isUpdatingLiveStudio = false }

        let previousDestinations = liveDestinations
        var requests: [SaveLiveDestinationRequest] = []

        for draft in drafts where draft.platform != .lipslayLive {
            let platform = draft.platform
            let existingDest = previousDestinations.first(where: { $0.platformEnum == platform })
            let existingNumericId = existingDest.flatMap { Int($0.id) }.flatMap { $0 > 0 ? $0 : nil }
            let cleanServer = PartnerURLNormalizer.cleanNonNullString(draft.rtmpServerUrl) ?? platform.defaultRtmpServerPlaceholder
            let cleanKey = PartnerURLNormalizer.cleanNonNullString(draft.streamKey)
            let hasAnyKey = (cleanKey ?? "").count >= 4 || (existingDest?.hasStreamKey ?? false)
            let effectiveEnabled = draft.isEnabled && (hasAnyKey || platform.supportsOneClickOAuth)
            let shouldAutoOAuth = platform.supportsOneClickOAuth && effectiveEnabled && !hasAnyKey

            requests.append(
                SaveLiveDestinationRequest(
                    id: existingNumericId,
                    platform: platform.rawValue,
                    label: platform.label,
                    isEnabled: effectiveEnabled,
                    rtmpServerUrl: cleanServer,
                    streamKey: cleanKey,
                    autoFetchOAuth: shouldAutoOAuth ? true : nil
                )
            )

            if let idx = liveDestinations.firstIndex(where: { $0.platformEnum == platform }) {
                liveDestinations[idx].rtmpServerUrl = cleanServer
                liveDestinations[idx].isEnabled = effectiveEnabled
                if let cleanKey, cleanKey.count >= 4 {
                    liveDestinations[idx].streamKeyMasked = "••••" + String(cleanKey.suffix(4))
                    liveDestinations[idx].hasStreamKey = true
                    liveDestinations[idx].isConfigured = true
                }
                liveDestinations[idx].statusLabel = effectiveEnabled ? "Armed" : "Standby"
            }
        }

        guard !requests.isEmpty else { return }

        do {
            let response = try await api.batchSaveLiveDestinations(requests)
            if !response.destinations.isEmpty {
                self.liveDestinations = Self.mergeLiveDestinationsWithDefaults(response.destinations)
            }
            showBanner(response.message)
        } catch {
            liveDestinations = previousDestinations
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func deleteLiveDestination(_ destination: LiveStreamDestination) async {
        let pEnum = destination.platformEnum
        if pEnum == .lipslayLive {
            showBanner("Lipslay Live FREE is your built-in native host channel and stays ready.", isError: false)
            return
        }

        if let idx = liveDestinations.firstIndex(where: { $0.platformEnum == pEnum }) {
            liveDestinations[idx] = LiveStreamDestination(
                id: "dest:\(pEnum.rawValue)",
                platform: pEnum.rawValue,
                label: pEnum.label,
                isEnabled: false,
                isConfigured: false,
                rtmpServerUrl: pEnum.defaultRtmpServerPlaceholder,
                streamKeyMasked: "",
                statusLabel: "Disconnected"
            )
        }
        PartnerHaptics.lightImpact()

        guard isAuthenticated else { return }
        do {
            let resp = try await api.deleteLiveDestination(destinationId: destination.id)
            showBanner(resp.message)
        } catch {
            handlePotentialUnauthorized(error)
        }
    }

    func configureAndSaveLiveSession(
        title: String,
        broadcastMode: LiveBroadcastMode,
        pinnedOfferRef: String,
        flashPromoBanner: String
    ) async {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "UAE Salon-at-Home & Bridal Glam Live Showcase"
            : title.trimmingCharacters(in: .whitespacesAndNewlines)
        let matchedOffer = offers.first {
            $0.offerRef.caseInsensitiveCompare(pinnedOfferRef) == .orderedSame
                || $0.id.caseInsensitiveCompare(pinnedOfferRef) == .orderedSame
        }
        let resolvedOfferRef = matchedOffer?.offerRef ?? (pinnedOfferRef.isEmpty ? "proj:lipslay-beauty-spa" : pinnedOfferRef)
        let resolvedOfferTitle = matchedOffer?.title ?? "Lipslay At-Home Salon & Bridal Specialists"
        let cleanPromo = flashPromoBanner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "⚡ LIVE PERK: Comment BOOK or tap Pinned Offer for 48h Escrow VIP Slot!"
            : flashPromoBanner.trimmingCharacters(in: .whitespacesAndNewlines)

        let previousSession = activeLiveSession
        activeLiveSession.title = cleanTitle
        activeLiveSession.broadcastMode = broadcastMode.rawValue
        activeLiveSession.pinnedOfferRef = resolvedOfferRef
        activeLiveSession.pinnedOfferTitle = resolvedOfferTitle
        activeLiveSession.flashPromoBanner = cleanPromo

        guard isAuthenticated else {
            showAuthSheet = true
            showBanner("Sign in free to launch your Multi-Live Shopping Studio session.", isError: false)
            return
        }

        isUpdatingLiveStudio = true
        defer { isUpdatingLiveStudio = false }

        let enabledPlatforms = liveDestinations.filter(\.isEnabled).map(\.platform)
        let existingSessionId = (!previousSession.isPlaceholderSession)
            ? Int(previousSession.id).flatMap({ $0 > 0 ? $0 : nil })
            : nil
        let payload = CreateLiveSessionRequest(
            id: existingSessionId,
            title: cleanTitle,
            broadcastMode: broadcastMode.rawValue,
            pinnedOfferRef: resolvedOfferRef,
            flashPromoBanner: cleanPromo,
            enabledPlatforms: enabledPlatforms.isEmpty ? [LiveDestinationPlatform.lipslayLive.rawValue] : enabledPlatforms
        )

        do {
            let response = try await api.createLiveSession(payload)
            if let serverSession = response.session {
                self.activeLiveSession = serverSession
                self.myLiveSessions = [serverSession] + self.myLiveSessions.filter { $0.id != serverSession.id }
            }
            showBanner(response.message)
        } catch {
            activeLiveSession = previousSession
            handlePotentialUnauthorized(error)
            if handlePotentialQuotaExceeded(error) {
                return
            }
            showBanner(error.localizedDescription, isError: true)
        }
    }

    func performLiveAction(
        action: String,
        pinnedOfferRef: String? = nil,
        flashPromoBanner: String? = nil,
        chatMessage: String? = nil
    ) async {
        guard isAuthenticated else {
            showAuthSheet = true
            showBanner("Sign in free to broadcast Multi-Live & pin shopping offers.", isError: false)
            return
        }

        if activeLiveSession.isPlaceholderSession {
            if action == "go_live" || action == "pin_offer" {
                await configureAndSaveLiveSession(
                    title: activeLiveSession.title,
                    broadcastMode: LiveBroadcastMode(rawValue: activeLiveSession.broadcastMode) ?? .cameraRtmp,
                    pinnedOfferRef: pinnedOfferRef ?? activeLiveSession.pinnedOfferRef,
                    flashPromoBanner: flashPromoBanner ?? activeLiveSession.flashPromoBanner
                )
            }
            guard !activeLiveSession.isPlaceholderSession else {
                showBanner("Create your Live Session first to generate a unique RTMPS stream & go live.", isError: true)
                return
            }
        }

        isUpdatingLiveStudio = true
        defer { isUpdatingLiveStudio = false }

        let previousSession = activeLiveSession

        // Local immediate state transition; reverted automatically if the API request fails
        switch action {
        case "go_live":
            activeLiveSession.status = "live"
            if activeLiveSession.concurrentViewers == 0 {
                activeLiveSession.concurrentViewers = 1
            }
        case "end_live":
            activeLiveSession.status = "ready"
            activeLiveSession.concurrentViewers = 0
        case "pin_offer":
            if let ref = PartnerURLNormalizer.cleanNonNullString(pinnedOfferRef) {
                activeLiveSession.pinnedOfferRef = ref
                if let matched = offers.first(where: { $0.offerRef.caseInsensitiveCompare(ref) == .orderedSame || $0.id.caseInsensitiveCompare(ref) == .orderedSame }) {
                    activeLiveSession.pinnedOfferTitle = matched.title
                }
            }
            if let banner = PartnerURLNormalizer.cleanNonNullString(flashPromoBanner) {
                activeLiveSession.flashPromoBanner = banner
            }
        case "send_chat":
            if let text = PartnerURLNormalizer.cleanNonNullString(chatMessage) {
                let hostMsg = LiveChatMessageItem(
                    senderName: currentUser?.name ?? "Creator Host",
                    sourcePlatform: "lipslay_live",
                    body: text,
                    isHost: true,
                    autoDmTriggered: false,
                    createdAt: "Just now"
                )
                activeLiveSession.chatMessages.append(hostMsg)
            }
        default:
            break
        }

        let payload = LiveSessionActionRequest(
            action: action,
            pinnedOfferRef: pinnedOfferRef,
            flashPromoBanner: flashPromoBanner,
            chatMessage: chatMessage
        )

        do {
            let response = try await api.performLiveSessionAction(
                sessionId: activeLiveSession.id,
                payload: payload
            )
            if let updatedSession = response.session {
                self.activeLiveSession = updatedSession
            } else if let appendedChat = response.chatMessage, action != "send_chat" {
                self.activeLiveSession.chatMessages.append(appendedChat)
            }
            if action != "send_chat" {
                showBanner(response.message)
            } else {
                PartnerHaptics.lightImpact()
            }
        } catch {
            activeLiveSession = previousSession
            handlePotentialUnauthorized(error)
            if handlePotentialQuotaExceeded(error) {
                return
            }
            showBanner(error.localizedDescription, isError: true)
        }
    }

    // MARK: - 4. Expert Boost Methods

    func loadExpertBoost() async {
        guard isAuthenticated else { return }
        isLoadingExpertBoost = true
        defer { isLoadingExpertBoost = false }

        do {
            self.expertBoost = try await api.fetchExpertBoost()
        } catch {
            handlePotentialUnauthorized(error)
        }
    }

    func saveExpertBoost() async {
        guard isAuthenticated else {
            showAuthSheet = true
            return
        }

        isSavingExpertBoost = true
        defer { isSavingExpertBoost = false }

        do {
            let updated = try await api.updateExpertBoost(
                isEnabled: expertBoost.isEnabled,
                commissionPct: expertBoost.commissionPct,
                headline: expertBoost.headline,
                avgBookingValueAed: expertBoost.avgBookingValueAed,
                autoSyncReels: expertBoost.autoSyncReels
            )
            self.expertBoost = updated
            let stateText = updated.isEnabled
                ? "Expert Boost active at \(AEDFormatter.pct(updated.commissionPct))"
                : "Expert Boost paused"
            showBanner(stateText)
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
        }
    }

    // MARK: - 5. Wallet, IBAN Bank Settlement & Account Deletion

    func loadWalletSummary() async {
        guard isAuthenticated else { return }
        isLoadingWallet = true
        defer { isLoadingWallet = false }

        do {
            var summary = try await api.fetchWalletSummary()
            if let serverIban = PartnerURLNormalizer.cleanNonNullString(summary.savedIban) {
                defaults.set(serverIban, forKey: CacheKey.savedIban)
            } else if let localIban = PartnerURLNormalizer.cleanNonNullString(defaults.string(forKey: CacheKey.savedIban)) {
                summary.savedIban = localIban
            }

            if let serverHolder = PartnerURLNormalizer.cleanNonNullString(summary.savedAccountHolder) {
                defaults.set(serverHolder, forKey: CacheKey.savedAccountHolder)
            } else if let localHolder = PartnerURLNormalizer.cleanNonNullString(defaults.string(forKey: CacheKey.savedAccountHolder)) {
                summary.savedAccountHolder = localHolder
            }

            if let serverBank = PartnerURLNormalizer.cleanNonNullString(summary.savedBankName) {
                defaults.set(serverBank, forKey: CacheKey.savedBankName)
            } else if let localBank = PartnerURLNormalizer.cleanNonNullString(defaults.string(forKey: CacheKey.savedBankName)) {
                summary.savedBankName = localBank
            }

            self.walletSummary = summary
            self.marketplaceSummary.availableBalanceAed = summary.availableBalanceAed
            self.marketplaceSummary.escrowBalanceAed = summary.escrowBalanceAed
            if summary.availableBalanceAed > self.subscriptionStatus.walletUpgrade.settlementBalanceAed {
                self.subscriptionStatus.walletUpgrade.settlementBalanceAed = summary.availableBalanceAed
                self.subscriptionStatus.walletUpgrade.canAffordCreatorProMonthly = summary.availableBalanceAed >= 29.0
                self.subscriptionStatus.walletUpgrade.canAffordStudioMaxMonthly = summary.availableBalanceAed >= 79.0
            }
        } catch {
            handlePotentialUnauthorized(error)
        }
    }

    func submitWithdrawal(
        amountAed: Double,
        payoutMethod: String,
        iban: String,
        accountHolder: String,
        bankName: String = ""
    ) async -> Bool {
        guard isAuthenticated else {
            showAuthSheet = true
            return false
        }

        let normalizedIban = iban
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        let cleanHolder = accountHolder.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBank = bankName.trimmingCharacters(in: .whitespacesAndNewlines)

        guard amountAed > 0 else {
            showBanner("Please enter a valid settlement amount in AED.", isError: true)
            return false
        }
        guard amountAed >= walletSummary.minimumWithdrawalAed else {
            showBanner("Minimum settlement is \(AEDFormatter.aed(walletSummary.minimumWithdrawalAed, decimals: false)).", isError: true)
            return false
        }
        guard amountAed <= walletSummary.availableBalanceAed else {
            showBanner("Amount exceeds your cleared settlement balance.", isError: true)
            return false
        }
        guard cleanBank.count >= 2 else {
            showBanner("Please enter your bank name (e.g. Emirates NBD, ADCB, Mashreq).", isError: true)
            return false
        }
        guard normalizedIban.count >= 8 else {
            showBanner("Please enter a valid IBAN (e.g., AE07... for UAE banks).", isError: true)
            return false
        }
        guard cleanHolder.count >= 3 else {
            showBanner("Please enter the bank account holder's full legal name.", isError: true)
            return false
        }

        isSubmittingWithdrawal = true
        defer { isSubmittingWithdrawal = false }

        let mappedMethod = (payoutMethod == "international_iban" || payoutMethod == "bank_transfer")
            ? "bank_transfer"
            : "uae_bank_iban"

        do {
            let request = WithdrawalRequest(
                amountAed: amountAed,
                payoutMethod: mappedMethod,
                iban: normalizedIban,
                accountHolder: cleanHolder,
                bankName: cleanBank
            )
            let response = try await api.requestWithdrawal(request)
            defaults.set(normalizedIban, forKey: CacheKey.savedIban)
            defaults.set(cleanHolder, forKey: CacheKey.savedAccountHolder)
            defaults.set(cleanBank, forKey: CacheKey.savedBankName)
            walletSummary.savedIban = normalizedIban
            walletSummary.savedAccountHolder = cleanHolder
            walletSummary.savedBankName = cleanBank
            showBanner(response.message)
            await loadWalletSummary()
            return true
        } catch {
            handlePotentialUnauthorized(error)
            showBanner(error.localizedDescription, isError: true)
            return false
        }
    }

    /// Apple Guideline `5.1.1(v)` — 1-Click In-App Account Deletion Request.
    func requestPermanentAccountDeletion() async -> Bool {
        guard isAuthenticated else { return false }

        isDeletingAccount = true
        defer { isDeletingAccount = false }

        do {
            PartnerVoipCallManager.shared.stopIncomingCallWatcher()
            if PartnerVoipCallManager.shared.activeCall != nil || PartnerVoipCallManager.shared.incomingCall != nil {
                PartnerVoipCallManager.shared.endActiveOrIncomingCall()
            }
            await PartnerPushNotificationManager.shared.unbindCurrentTokensBeforeLogout()
            let response = try await api.requestAccountDeletion()
            resetToGuestState()
            showBanner(response.message)
            return true
        } catch {
            showBanner(error.localizedDescription, isError: true)
            return false
        }
    }

    // MARK: - 6. Cloud Creator Toolkit Subscription (Stripe Card & Settlement Balance Upgrade; StoreKit 2 Disabled per Owner SDK Lock)

    // OWNER SDK LOCK NOTE (2026-11-16): Google Play Billing / Google Pay and Apple IAP / Apple Pay are strictly DISABLED until the Owner explicitly provides and activates their official SDK credentials. All subscriptions, plans, Power Passes, Wallet top-ups, VIP upgrades, broadcasts, and boosts run 100% via Lipslay's native In-App Stripe Card PaymentSheet + Lipslay Wallet.
    static let APPLE_SDK_ENABLED = false
    static let APPLE_PAY_ENABLED = false

    var activeCloudPlanEnum: CreatorPlanCode {
        subscriptionStatus.currentSubscription.planEnum
    }

    var effectiveClearedSettlementAed: Double {
        max(
            subscriptionStatus.walletUpgrade.settlementBalanceAed,
            walletSummary.availableBalanceAed
        )
    }

    func openCloudPlansSheet(
        preferredInterval: CreatorBillingInterval? = nil,
        clearQuotaNotice: Bool = true
    ) {
        if let preferredInterval {
            selectedBillingInterval = preferredInterval
        }
        if clearQuotaNotice {
            quotaExceededAlertMessage = nil
        }
        PartnerHaptics.lightImpact()
        showCloudPlansSheet = true
        Task {
            async let pTask: Void = loadStoreKitProducts()
            async let sTask: Void = loadSubscriptionStatus()
            _ = await (pTask, sTask)
        }
    }

    func loadStoreKitProducts() async {
        guard appleIapSdkEnabled else { return }
        do {
            let products = try await Product.products(for: CreatorCloudPlan.storeKitProductIds)
            var map: [String: Product] = [:]
            for product in products {
                map[product.id] = product
            }
            if !map.isEmpty {
                self.storeKitProductsById = map
            }
        } catch {
            // Offline or Simulator without StoreKit Configuration file — AED fallback pricing remains displayed cleanly.
        }
    }

    func formattedCloudPlanPrice(
        for plan: CreatorCloudPlan,
        interval: CreatorBillingInterval
    ) -> String {
        if plan.isFreeStarter {
            return "AED 0"
        }
        if appleIapSdkEnabled {
            let productId = plan.storeKitProductId(for: interval)
            if !productId.isEmpty, let skProduct = storeKitProductsById[productId] {
                return skProduct.displayPrice
            }
        }
        let aedPrice = plan.priceAed(for: interval)
        return AEDFormatter.aed(aedPrice, decimals: false)
    }

    func loadSubscriptionStatus() async {
        isLoadingSubscription = true
        defer { isLoadingSubscription = false }

        if isAuthenticated {
            do {
                var status = try await api.fetchSubscriptionStatus()
                if walletSummary.availableBalanceAed > status.walletUpgrade.settlementBalanceAed {
                    status.walletUpgrade.settlementBalanceAed = walletSummary.availableBalanceAed
                    status.walletUpgrade.canAffordCreatorProMonthly = walletSummary.availableBalanceAed >= 29.0
                    status.walletUpgrade.canAffordStudioMaxMonthly = walletSummary.availableBalanceAed >= 79.0
                }
                self.subscriptionStatus = status
                Self.saveCachedSubscriptionStatus(status, to: defaults)
                return
            } catch {
                handlePotentialUnauthorized(error)
            }
        }

        if let cached = Self.readCachedSubscriptionStatus(from: defaults), isAuthenticated {
            self.subscriptionStatus = cached
        } else {
            var fallback = SubscriptionStatusResponse()
            fallback.walletUpgrade.settlementBalanceAed = walletSummary.availableBalanceAed
            fallback.walletUpgrade.canAffordCreatorProMonthly = walletSummary.availableBalanceAed >= 29.0
            fallback.walletUpgrade.canAffordStudioMaxMonthly = walletSummary.availableBalanceAed >= 79.0
            self.subscriptionStatus = fallback
        }
    }

    /// 1-Tap Read-Only Plan & Monthly Quota Sync (`CreatorCloudPlansSheet` toolbar & footer).
    func refreshSubscriptionStatus() async {
        isProcessingSubscription = true
        activeProcessingPlanCode = "sync"
        defer {
            isProcessingSubscription = false
            activeProcessingPlanCode = nil
        }
        await loadSubscriptionStatus()
        if isAuthenticated {
            showBanner("Plan & monthly quotas updated (\(subscriptionStatus.currentSubscription.planName)).")
        } else {
            showBanner("Showing live Creator Plan & Quota comparison.", isError: false)
        }
    }

    // MARK: - Persistence Helpers

    private struct MessengerDiskCachePayload: Codable, Sendable {
        var userId: Int
        var conversations: [MessengerConversation]
        var messagesByConversation: [String: [MessengerMessage]]
        var updatedAt: Date
    }

    nonisolated private static let legacyMessengerDiskCacheFileName = "lipslay_partner_messenger_cache_v1.json"
    nonisolated private static let messengerCacheQueue = DispatchQueue(
        label: "com.lipslay.partnerhub.messenger.diskcache",
        qos: .utility
    )
    nonisolated private static let messengerCacheGenerationLock = NSLock()
    nonisolated(unsafe) private static var messengerCacheGeneration: UInt64 = 0

    nonisolated private static func currentMessengerCacheGeneration() -> UInt64 {
        messengerCacheGenerationLock.lock()
        defer { messengerCacheGenerationLock.unlock() }
        return messengerCacheGeneration
    }

    @discardableResult
    nonisolated private static func bumpMessengerCacheGeneration() -> UInt64 {
        messengerCacheGenerationLock.lock()
        defer { messengerCacheGenerationLock.unlock() }
        messengerCacheGeneration &+= 1
        return messengerCacheGeneration
    }

    nonisolated private static func messengerCachesDirectoryURL() -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
    }

    nonisolated private static func messengerDiskCacheURL(forUserId userId: Int) -> URL? {
        guard userId > 0 else { return nil }
        return messengerCachesDirectoryURL()?
            .appendingPathComponent("lipslay_partner_messenger_cache_v1_\(userId).json")
    }

    private func persistMessengerDiskCache() {
        guard isAuthenticated, let userIdSnapshot = currentUser?.id, userIdSnapshot > 0 else { return }
        let conversationsSnapshot = conversations
        var trimmedMessages: [String: [MessengerMessage]] = [:]
        trimmedMessages.reserveCapacity(messagesByConversation.count)
        for (convId, msgs) in messagesByConversation {
            trimmedMessages[convId] = msgs.count > 50 ? Array(msgs.suffix(50)) : msgs
        }
        let payload = MessengerDiskCachePayload(
            userId: userIdSnapshot,
            conversations: conversationsSnapshot,
            messagesByConversation: trimmedMessages,
            updatedAt: Date()
        )
        let generation = Self.currentMessengerCacheGeneration()
        Self.messengerCacheQueue.async {
            guard Self.currentMessengerCacheGeneration() == generation else { return }
            Self.writeMessengerDiskCache(payload)
        }
    }

    nonisolated private static func writeMessengerDiskCache(_ payload: MessengerDiskCachePayload) {
        guard payload.userId > 0,
              let url = messengerDiskCacheURL(forUserId: payload.userId),
              let encoded = try? JSONEncoder().encode(payload) else {
            return
        }
        try? encoded.write(to: url, options: .atomic)
    }

    nonisolated private static func readMessengerDiskCache(expectedUserId: Int?) -> MessengerDiskCachePayload? {
        guard let expectedUserId, expectedUserId > 0 else { return nil }
        return messengerCacheQueue.sync {
            guard let url = messengerDiskCacheURL(forUserId: expectedUserId),
                  let data = try? Data(contentsOf: url),
                  let decoded = try? JSONDecoder().decode(MessengerDiskCachePayload.self, from: data),
                  decoded.userId == expectedUserId else {
                return nil
            }
            return decoded
        }
    }

    nonisolated private static func clearMessengerDiskCache(userId: Int?) {
        _ = bumpMessengerCacheGeneration()
        messengerCacheQueue.async {
            if let userId, userId > 0, let scopedURL = messengerDiskCacheURL(forUserId: userId) {
                try? FileManager.default.removeItem(at: scopedURL)
            }
            if let legacyURL = messengerCachesDirectoryURL()?.appendingPathComponent(legacyMessengerDiskCacheFileName) {
                try? FileManager.default.removeItem(at: legacyURL)
            }
        }
    }

    private static func saveCachedSubscriptionStatus(_ status: SubscriptionStatusResponse, to defaults: UserDefaults) {
        guard let encoded = try? JSONEncoder().encode(status) else { return }
        defaults.set(encoded, forKey: CacheKey.subscriptionStatus)
    }

    private static func readCachedSubscriptionStatus(from defaults: UserDefaults) -> SubscriptionStatusResponse? {
        guard let data = defaults.data(forKey: CacheKey.subscriptionStatus) else { return nil }
        return try? JSONDecoder().decode(SubscriptionStatusResponse.self, from: data)
    }

    private static func saveCachedMarketplace(_ response: MarketplaceResponse, to defaults: UserDefaults) {
        guard let encoded = try? JSONEncoder().encode(response) else { return }
        defaults.set(encoded, forKey: CacheKey.marketplaceCatalog)
    }

    private static func readCachedMarketplace(from defaults: UserDefaults) -> MarketplaceResponse? {
        guard let data = defaults.data(forKey: CacheKey.marketplaceCatalog) else { return nil }
        return try? JSONDecoder().decode(MarketplaceResponse.self, from: data)
    }

    private static func saveCachedCreatorCampaigns(_ campaigns: [CreatorCampaign], to defaults: UserDefaults) {
        guard let encoded = try? JSONEncoder().encode(campaigns) else { return }
        defaults.set(encoded, forKey: CacheKey.creatorCampaigns)
    }

    private static func readCachedCreatorCampaigns(from defaults: UserDefaults) -> [CreatorCampaign]? {
        guard let data = defaults.data(forKey: CacheKey.creatorCampaigns) else { return nil }
        return try? JSONDecoder().decode([CreatorCampaign].self, from: data)
    }

    private static func readSavedLinks(from defaults: UserDefaults) -> [GeneratedPartnerLink] {
        guard let data = defaults.data(forKey: CacheKey.savedLinks),
              let decoded = try? JSONDecoder().decode([GeneratedPartnerLink].self, from: data) else {
            return []
        }
        return decoded
    }

    // MARK: - Guest-Browsable Starter Catalog (Zero Fake Balances — All 6 Canonical Categories)

    static let curatedStarterCatalog: [MarketplaceOffer] = [
        MarketplaceOffer(
            id: "proj:lipslay-beauty-spa",
            offerRef: "proj:lipslay-beauty-spa",
            title: "Lipslay At-Home Salon & Bridal Specialists",
            subtitle: "Promote verified ladies salon, hair, nails, and bridal home bookings across Dubai, Sharjah & Abu Dhabi.",
            category: "Beauty & Spa",
            categoryKey: "beauty_spa",
            projectSlug: "lipslay-beauty-spa",
            projectName: "Lipslay UAE",
            isExternalWebsite: false,
            grossCommissionRate: 15.0,
            commissionPct: 12.0,
            avgOrderAed: 350.0,
            estEarningAed: 42.0,
            payoutBadgeText: "12% Commission (~AED 42)",
            escrowHours: 48,
            cookieDays: 180,
            destinationUrl: "https://lipslay.ae/agencies/all/p/lipslay",
            shareUrl: "https://lipslay.ae/partner-hub/r/PARTNER?offer=proj%3Alipslay-beauty-spa",
            reelHook: "Booked salon-at-home in Dubai in 60 seconds!",
            city: "Dubai & Sharjah",
            chatPeerName: "Lipslay Official Agency"
        ),
        MarketplaceOffer(
            id: "expert:mahak",
            offerRef: "expert:mahak",
            offerKind: "expert_boost",
            title: "Mahak — Senior Beauty & Bridal Specialist",
            subtitle: "Direct creator boost for verified home bridal makeup, hairstyling, and luxury facials in Dubai & Sharjah.",
            category: "Experts",
            categoryKey: "experts",
            projectSlug: "lipslay-experts",
            projectName: "Lipslay Specialist",
            isExternalWebsite: false,
            grossCommissionRate: 10.0,
            commissionPct: 8.0,
            avgOrderAed: 400.0,
            estEarningAed: 32.0,
            payoutBadgeText: "8% Commission (~AED 32)",
            escrowHours: 48,
            cookieDays: 180,
            destinationUrl: "https://lipslay.ae/agencies/all/p/lipslay",
            shareUrl: "https://lipslay.ae/partner-hub/r/PARTNER?offer=expert%3Amahak",
            reelHook: "Bridal & party glam at home with Mahak!",
            city: "Dubai & Sharjah",
            chatPeerName: "Mahak"
        ),
        MarketplaceOffer(
            id: "proj:lipslay-shop",
            offerRef: "proj:lipslay-shop",
            title: "Lipslay Pro Beauty & B2B Storefront",
            subtitle: "Share curated skincare, haircare, and salon-grade beauty kits delivered across the UAE.",
            category: "Shop & B2B",
            categoryKey: "shop_b2b",
            projectSlug: "lipslay-shop",
            projectName: "Lipslay Shop",
            isExternalWebsite: false,
            grossCommissionRate: 10.0,
            commissionPct: 8.0,
            avgOrderAed: 280.0,
            estEarningAed: 22.4,
            payoutBadgeText: "8% Commission (~AED 22)",
            escrowHours: 48,
            cookieDays: 180,
            destinationUrl: "https://lipslay.ae/shop",
            shareUrl: "https://lipslay.ae/partner-hub/r/PARTNER?offer=proj%3Alipslay-shop",
            reelHook: "Salon-grade skincare & hair kits delivered same-day in UAE!",
            city: "All UAE",
            chatPeerName: "Lipslay Commerce Desk"
        ),
        MarketplaceOffer(
            id: "proj:hamsafar",
            offerRef: "proj:hamsafar",
            title: "Hamsafar Royal Matrimony Worldwide",
            subtitle: "Worldwide creator attribution for verified family & matrimonial memberships across UAE, UK, PK & Global.",
            category: "Matrimony",
            categoryKey: "matrimony",
            projectSlug: "hamsafar",
            projectName: "Hamsafar Global",
            isExternalWebsite: false,
            grossCommissionRate: 18.75,
            commissionPct: 15.0,
            avgOrderAed: 300.0,
            estEarningAed: 45.0,
            payoutBadgeText: "15% Commission (~AED 45)",
            escrowHours: 48,
            cookieDays: 180,
            destinationUrl: "https://lipslay.ae/hamsafar",
            shareUrl: "https://lipslay.ae/partner-hub/r/PARTNER?offer=proj%3Ahamsafar",
            reelHook: "Trusted worldwide family matchmaking on Hamsafar!",
            city: "Worldwide",
            chatPeerName: "Hamsafar Concierge"
        ),
        MarketplaceOffer(
            id: "proj:external-web",
            offerRef: "proj:external-web",
            offerKind: "external_website",
            title: "Verified External Partner Websites & Brands",
            subtitle: "Promote verified partner e-commerce & booking websites connected to the Lipslay Universal Attribution Bridge.",
            category: "Web Brands",
            categoryKey: "external_brands",
            projectSlug: "external-web",
            projectName: "Partner Web Network",
            isExternalWebsite: true,
            grossCommissionRate: 12.5,
            commissionPct: 10.0,
            avgOrderAed: 320.0,
            estEarningAed: 32.0,
            payoutBadgeText: "10% Commission (~AED 32)",
            escrowHours: 48,
            cookieDays: 180,
            destinationUrl: "https://lipslay.ae",
            shareUrl: "https://lipslay.ae/partner-hub/r/PARTNER?offer=proj%3Aexternal-web",
            reelHook: "Shop verified GCC partner brands with 48h buyer protection!",
            city: "GCC & Global",
            chatPeerName: "Brand Partnerships Desk"
        )
    ]

    // MARK: - Guest-Browsable Open Creator Campaign Briefs (`Campaigns` — Zero Fake User Earnings)

    static let curatedCreatorCampaigns: [CreatorCampaign] = [
        CreatorCampaign(
            id: "camp:lipslay-beauty-spa",
            offerId: "proj:lipslay-beauty-spa",
            partnerName: "Lipslay UAE",
            title: "At-Home Salon & Bridal Transformation Reel",
            category: "Beauty & Spa",
            allowedPlatforms: ["tiktok", "instagram", "youtube", "snapchat", "facebook", "lipslay_reel"],
            cpaCommissionPct: 12.0,
            perPostBountyAed: 25.0,
            minVerifiedClicks: 25,
            requiredTag: "@lipslay.ae",
            requiredHashtags: "#LipslayUAE #SalonAtHome #DubaiBeauty #LipslayPartner",
            briefInstructions: "Film a 15–45s vertical video highlighting how fast ladies book salon, hair, nails, or bridal beauty at home in Dubai & Sharjah. Add your tracking link in bio/caption.",
            escrowFunded: true
        ),
        CreatorCampaign(
            id: "camp:expert-mahak",
            offerId: "expert:mahak",
            partnerName: "Lipslay Specialist",
            title: "Bridal & Party Glam Spotlight — Mahak",
            category: "Experts",
            allowedPlatforms: ["instagram", "tiktok", "snapchat", "lipslay_reel"],
            cpaCommissionPct: 8.0,
            perPostBountyAed: 20.0,
            minVerifiedClicks: 20,
            requiredTag: "@lipslay.ae",
            requiredHashtags: "#LipslayExperts #DubaiBridalMakeup #SalonAtHome",
            briefInstructions: "Share bridal or party makeup highlights featuring specialist Mahak in Dubai & Sharjah with your attributed Lipslay booking shortlink.",
            escrowFunded: true
        ),
        CreatorCampaign(
            id: "camp:lipslay-shop",
            offerId: "proj:lipslay-shop",
            partnerName: "Lipslay Shop",
            title: "Pro Skincare & Salon Kit Unboxing",
            category: "Shop & B2B",
            allowedPlatforms: ["tiktok", "instagram", "youtube", "facebook", "lipslay_reel"],
            cpaCommissionPct: 8.0,
            perPostBountyAed: 15.0,
            minVerifiedClicks: 20,
            requiredTag: "@lipslay.ae",
            requiredHashtags: "#LipslayShop #UAESkincare #SalonPro #LipslayPartner",
            briefInstructions: "Showcase your favorite skincare, haircare, or salon beauty kit from Lipslay Shop with same-day UAE delivery and attach your tracking shortlink.",
            escrowFunded: true
        ),
        CreatorCampaign(
            id: "camp:hamsafar",
            offerId: "proj:hamsafar",
            partnerName: "Hamsafar Global",
            title: "Hamsafar Worldwide Family Matchmaking Story",
            category: "Matrimony",
            allowedPlatforms: ["instagram", "tiktok", "youtube", "facebook"],
            cpaCommissionPct: 15.0,
            perPostBountyAed: 30.0,
            minVerifiedClicks: 30,
            requiredTag: "@lipslay.ae",
            requiredHashtags: "#Hamsafar #HamsafarMatrimony #TrustedMatchmaking",
            briefInstructions: "Share how verified families across UAE, UK, Pakistan & worldwide connect respectfully through Hamsafar Royal Matrimony using your partner link.",
            escrowFunded: true
        ),
        CreatorCampaign(
            id: "camp:external-web",
            offerId: "proj:external-web",
            partnerName: "Partner Web Network",
            title: "Verified GCC Partner Brand Haul & Review",
            category: "Web Brands",
            allowedPlatforms: ["tiktok", "instagram", "youtube", "snapchat", "facebook"],
            cpaCommissionPct: 10.0,
            perPostBountyAed: 20.0,
            minVerifiedClicks: 25,
            requiredTag: "@lipslay.ae",
            requiredHashtags: "#LipslayPartner #GCCShopping #VerifiedBrands",
            briefInstructions: "Review any verified external partner brand in the Lipslay Marketplace, share your 180-day cookie shortlink, and earn both campaign milestone credit + booking Commission.",
            escrowFunded: true
        )
    ]

    // MARK: - Social Auto-Post, 12-Tool Arsenal & 5-Layer Academy Static Builders

    private static func defaultSocialAccounts() -> [ConnectedSocialAccount] {
        AutoPostPlatform.connectablePlatforms.map { platform in
            ConnectedSocialAccount(
                id: "social:\(platform.rawValue)",
                platform: platform.rawValue,
                handle: "",
                accountType: "creator",
                isConnected: false,
                oauthVerified: false,
                autopilotEnabled: false,
                approvalMode: AutoPostApprovalMode.oneTapApprove.rawValue,
                postsPerDay: 1,
                preferredCategories: ["beauty_spa", "experts"],
                commentDmEnabled: true,
                commentDmKeyword: "LINK"
            )
        }
    }

    private static func mergeSocialAccountsWithDefaults(_ serverAccounts: [ConnectedSocialAccount]) -> [ConnectedSocialAccount] {
        var result: [ConnectedSocialAccount] = []
        for platform in AutoPostPlatform.connectablePlatforms {
            if let existing = serverAccounts.first(where: { $0.platformEnum == platform }) {
                result.append(existing)
            } else {
                result.append(
                    ConnectedSocialAccount(
                        id: "social:\(platform.rawValue)",
                        platform: platform.rawValue,
                        isConnected: false
                    )
                )
            }
        }
        return result
    }

    static let curatedWinningRadar: [WinningProductRadarItem] = [
        WinningProductRadarItem(
            id: "radar:lipslay-beauty-spa",
            offerRef: "proj:lipslay-beauty-spa",
            projectId: "lipslay-beauty-spa",
            expertOfferId: "proj:lipslay-beauty-spa",
            title: "Dubai & Sharjah Ladies Salon-at-Home",
            category: "Beauty & Spa",
            trendBadge: "🔥 High Reel Velocity",
            conversionRatePct: 7.2,
            avgCommissionAed: 42.0,
            recommendedPlatform: "tiktok",
            viralHookHint: "POV: When a verified bridal & salon specialist arrives at your door in 45 mins ✨"
        ),
        WinningProductRadarItem(
            id: "radar:expert-mahak",
            offerRef: "expert:mahak",
            projectId: "lipslay-experts",
            expertOfferId: "expert:mahak",
            title: "Bridal & Party Glam Specialist — Mahak",
            category: "Experts",
            trendBadge: "⚡ Top Story Clicks",
            conversionRatePct: 6.5,
            avgCommissionAed: 32.0,
            recommendedPlatform: "instagram",
            viralHookHint: "UAE party season secret: book verified home makeup artists in 3 taps!"
        ),
        WinningProductRadarItem(
            id: "radar:hamsafar",
            offerRef: "proj:hamsafar",
            projectId: "hamsafar",
            expertOfferId: "proj:hamsafar",
            title: "Hamsafar Royal Matrimony Worldwide",
            category: "Matrimony",
            trendBadge: "🌍 Global High Commission",
            conversionRatePct: 5.8,
            avgCommissionAed: 45.0,
            recommendedPlatform: "youtube",
            viralHookHint: "How families in UAE, UK & PK connect safely on Hamsafar Royal Matrimony."
        ),
        WinningProductRadarItem(
            id: "radar:lipslay-shop",
            offerRef: "proj:lipslay-shop",
            projectId: "lipslay-shop",
            expertOfferId: "proj:lipslay-shop",
            title: "Lipslay Pro Skincare & Beauty Kits",
            category: "Shop & B2B",
            trendBadge: "🛍️ Fast Repeat Orders",
            conversionRatePct: 6.1,
            avgCommissionAed: 24.0,
            recommendedPlatform: "facebook",
            viralHookHint: "Unboxing salon-grade skincare delivered same-day in the UAE!"
        )
    ]

    private static func composeLocalizedInstantPost(
        offer: MarketplaceOffer,
        platform: AutoPostPlatform,
        language: CreatorContentLanguage,
        promoCode: String,
        publishMode: String
    ) -> AutoPostQueueItem {
        let shareUrl = offer.effectiveShareUrl(partnerCode: promoCode)
        let hook: String
        let caption: String

        switch language {
        case .ur:
            hook = "Ghar baithe verified UAE salon & beauty booking sirf 60 seconds mein — \(offer.title) ✨"
            caption = "Traffic aur waiting khatam! Lipslay ke verified specialists aur 48-hour escrow buyer protection ke sath abhi slot book karein."
        case .ar:
            hook = "احجزي أخصائيات التجميل والصالون المنزلي المعتمدات في الإمارات خلال 60 ثانية — \(offer.title) ✨"
            caption = "خدمة منزلية موثوقة مع حماية الضمان لمدة 48 ساعة وتأكيد فوري للموعد عبر منصة Lipslay."
        case .tl:
            hook = "Verified salon & glam service diretso sa bahay mo sa UAE in 60 seconds — \(offer.title) ✨"
            caption = "Skip ang traffic! Mag-book ng verified Lipslay specialists na may 48h escrow buyer protection gamit ang link ko."
        case .en:
            hook = offer.reelHook.isEmpty
                ? "Booked verified UAE home glam in 60 seconds — \(offer.title) ✨"
                : "\(offer.reelHook) ✨"
            caption = "\(offer.subtitle) Protected by 48-hour escrow & 180-day creator attribution."
        }

        let tags = "#ad #LipslayPartner \(offer.hashtags)"
        return AutoPostQueueItem(
            projectId: offer.projectSlug,
            expertOfferId: offer.offerRef,
            offerTitle: offer.title,
            platform: platform.rawValue,
            language: language.rawValue,
            publishMode: publishMode,
            status: publishMode == "instant" ? "ready" : "pending_approval",
            hook: hook,
            caption: caption,
            hashtags: tags,
            trackingUrl: shareUrl,
            promoCode: promoCode,
            scheduledFor: publishMode == "instant" ? "Instant Share" : "Queued Today",
            estimatedPayoutAed: max(20.0, offer.estEarningAed)
        )
    }

    static let curatedArsenalTools: [CreatorArsenalToolItem] = [
        CreatorArsenalToolItem(
            id: "tool-1-bio-shop",
            number: 1,
            title: "@handle Link-in-Bio Mini-Shop",
            subtitle: "Personal storefront at lipslay.ae/partner-hub/u/{handle} curating your top offers.",
            badge: "Live Builder",
            systemIcon: "storefront.fill",
            actionKey: "bio_shop"
        ),
        CreatorArsenalToolItem(
            id: "tool-2-promo-code",
            number: 2,
            title: "Named Vanity Promo Code",
            subtitle: "Claim memorable verbal codes (e.g. ZOYA15) for Reels & podcasts.",
            badge: "180d Attribution",
            systemIcon: "tag.fill",
            actionKey: "promo_code"
        ),
        CreatorArsenalToolItem(
            id: "tool-3-ai-script",
            number: 3,
            title: "AI Viral Hook & Faceless Script",
            subtitle: "Instant 3-hook + hands-only B-roll shot list in Urdu, Arabic, English & Tagalog.",
            badge: "UR • AR • EN",
            systemIcon: "wand.and.stars.inverse",
            actionKey: "ai_script"
        ),
        CreatorArsenalToolItem(
            id: "tool-4-qr-standee",
            number: 4,
            title: "Smart Digital QR Standee",
            subtitle: "High-DPI CoreImage print & salon mirror QR poster with your promo code.",
            badge: "960px Print",
            systemIcon: "qrcode.viewfinder",
            actionKey: "qr_standee"
        ),
        CreatorArsenalToolItem(
            id: "tool-5-whatsapp-kit",
            number: 5,
            title: "WhatsApp Status & Broadcast Kit",
            subtitle: "Ready-to-forward status blurbs for ladies community groups & family circles.",
            badge: "1-Tap Copy",
            systemIcon: "message.badge.waveform.fill",
            actionKey: "copy_template",
            readyCopyTemplate: "Ladies! Book verified Lipslay salon & bridal specialists straight to your home in Dubai & Sharjah ✨ 48h escrow safety — tap my verified link: https://lipslay.ae/partner-hub/r/PARTNER #ad #LipslayPartner"
        ),
        CreatorArsenalToolItem(
            id: "tool-6-comment-dm",
            number: 6,
            title: "Comment-to-DM Keyword Script",
            subtitle: "High-engagement 'Comment LINK' pinned comment & DM reply template.",
            badge: "Auto-DM",
            systemIcon: "bubble.left.and.exclamationmark.bubble.right.fill",
            actionKey: "copy_template",
            readyCopyTemplate: "Comment 'LINK' below and I will send you the direct verified Lipslay booking link + my VIP promo code! ✨ #ad #LipslayPartner"
        ),
        CreatorArsenalToolItem(
            id: "tool-7-ad-disclosure",
            number: 7,
            title: "Safe #ad & Brand Disclosure Formatter",
            subtitle: "Appends FTC / UAE Media Council compliant #ad #LipslayPartner tags automatically.",
            badge: "100% Safe",
            systemIcon: "checkmark.shield.fill",
            actionKey: "copy_template",
            readyCopyTemplate: "#ad #LipslayPartner #LipslayUAE #SalonAtHome #VerifiedBooking"
        ),
        CreatorArsenalToolItem(
            id: "tool-8-subid-tracker",
            number: 8,
            title: "Sub-ID Channel Attribution Builder",
            subtitle: "Tag links by source (tiktok_bio, ig_story, yt_shorts) to see which channel converts.",
            badge: "Link Studio",
            systemIcon: "slider.horizontal.3",
            actionKey: "open_link_studio"
        ),
        CreatorArsenalToolItem(
            id: "tool-9-payout-calc",
            number: 9,
            title: "Commission & Milestone Estimator",
            subtitle: "Preview net 80% creator share across AED, SAR, QAR, OMR, BHD & USD.",
            badge: "Multi-Currency",
            systemIcon: "function",
            actionKey: "open_marketplace"
        ),
        CreatorArsenalToolItem(
            id: "tool-10-gcc-calendar",
            number: 10,
            title: "UAE & GCC Bridal / Eid Peak Calendar",
            subtitle: "Pre-built hooks for Weekend Glam, Bridal Season, Ramadan & Eid rush.",
            badge: "Seasonal",
            systemIcon: "calendar.badge.clock",
            actionKey: "copy_template",
            readyCopyTemplate: "Weekend & party glam slots fill up fast in Dubai & Sharjah! Book your verified Lipslay home beauty specialist early here: https://lipslay.ae/partner-hub/r/PARTNER #ad #LipslayPartner"
        ),
        CreatorArsenalToolItem(
            id: "tool-11-faceless-broll",
            number: 11,
            title: "Faceless B-Roll Shot Checklist",
            subtitle: "4 camera-shy angles (kit arrival, brush close-up, app tap, final nails/hair).",
            badge: "Camera-Shy Friendly",
            systemIcon: "video.fill.badge.checkmark",
            actionKey: "ai_script"
        ),
        CreatorArsenalToolItem(
            id: "tool-12-story-sticker",
            number: 12,
            title: "IG / Snap Story Link Sticker CTA",
            subtitle: "High-tap sticker callouts that boost unique verified clicks by 2x.",
            badge: "Story Booster",
            systemIcon: "hand.tap.fill",
            actionKey: "copy_template",
            readyCopyTemplate: "Tap Here to Book Verified Home Salon in 60s ✨ (48h Escrow Protected) -> https://lipslay.ae/partner-hub/r/PARTNER #ad #LipslayPartner"
        )
    ]

    private static func composeLocalizedViralScript(
        topic: String,
        platform: AutoPostPlatform,
        language: CreatorContentLanguage,
        partnerCode: String
    ) -> AiViralScriptResult {
        let link = "https://lipslay.ae/partner-hub/r/\(partnerCode.isEmpty ? "PARTNER" : partnerCode)"

        switch language {
        case .ur:
            return AiViralScriptResult(
                topic: topic,
                platform: platform.rawValue,
                language: language.rawValue,
                hooks: [
                    "Dubai & Sharjah ladies! Salon traffic mein waqt zaya karna band karein — yeh 60s trick dekhein ✨",
                    "Bina chehra dikhaye (Faceless) ghar baithe \(topic) ka asli review!",
                    "3 wajoohaat kyun UAE brides Lipslay home specialists choose kar rahi hain!"
                ],
                facelessShots: [
                    "0–3s: Darwaze par clean beauty kit aane ka close-up + bold text hook.",
                    "3–10s: Sirf haathon aur brushes / skincare glow ka aesthetic B-roll (no face needed).",
                    "10–18s: Mobile screen par Lipslay specialist select karte hue aur promo code lagate hue.",
                    "18–25s: Final hair/nails look + 'Bio mein link hai ya LINK comment karein' text."
                ],
                scriptBody: "Agar aap UAE mein rehti hain to salon traffic mein ghanta kyun lagana? Lipslay app par verified ladies specialists seedha aapke ghar aati hain, aur payment 48-hour escrow mein safe rehti hai. Meri bio link par click karein ya mera code use karein!",
                captionWithDisclosure: "\(topic) ab ghar baithe book karein ✨ Link bio mein hai! \(link) #ad #LipslayPartner #LipslayUAE #SalonAtHome",
                ctaText: "Bio link tap karein ya 'LINK' comment karein!"
            )

        case .ar:
            return AiViralScriptResult(
                topic: topic,
                platform: platform.rawValue,
                language: language.rawValue,
                hooks: [
                    "وداعاً لزحمة الصالونات في دبي والشارقة — شاهدي كيف تحجزين جلستك في المنزل خلال دقيقة ✨",
                    "تجربتي مع \(topic) في البيت بدون إظهار الوجه وبنتيجة صالون خمس نجوم!",
                    "٣ أسباب تجعل خبيرات Lipslay الخيار الأول للعرائس والمناسبات في الإمارات."
                ],
                facelessShots: [
                    "٠–٣ ثوانٍ: لقطة قريبة لحقيبة التجميل المعقمة عند الوصول مع عنوان جذاب.",
                    "٣–١٠ ثوانٍ: لقطات جمالية لليدين وأدوات العناية بالبشرة أو الأظافر بدون إظهار الوجه.",
                    "١٠–١٨ ثانية: شاشة الهاتف أثناء اختيار الخبيرة وإدخال كود الخصم في Lipslay.",
                    "١٨–٢٥ ثانية: النتيجة النهائية مع دعوة للضغط على الرابط في البايو أو كتابة LINK."
                ],
                scriptBody: "لماذا تضيعين وقتك في الطريق بينما تصلك خبيرة تجميل معتمدة من Lipslay إلى منزلك؟ اختاري الخبيرة، شاهدي التقييمات الحقيقية، واحجزي بأمان مع ضمان ٤٨ ساعة. اضغطي على الرابط في البايو الآن!",
                captionWithDisclosure: "احجزي \(topic) في منزلك بكل راحة وأمان ✨ الرابط في البايو: \(link) #ad #LipslayPartner #LipslayUAE",
                ctaText: "اضغطي على رابط البايو أو اكتبي LINK في التعليقات!"
            )

        case .tl:
            return AiViralScriptResult(
                topic: topic,
                platform: platform.rawValue,
                language: language.rawValue,
                hooks: [
                    "Stop sitting sa Dubai traffic para lang magpa-salon — ganito kabilis ang home glam ✨",
                    "Faceless Reel idea: paano mag-book ng verified \(topic) sa UAE in 60 seconds!",
                    "3 reasons bakit paborito sa UAE ang Lipslay verified home specialists."
                ],
                facelessShots: [
                    "0–3s: Close-up ng malinis na beauty kit + bold hook text sa screen.",
                    "3–10s: Hands-only B-roll ng nail prep, hair styling, o skincare.",
                    "10–18s: Phone screen na pumipili ng Lipslay specialist at promo code.",
                    "18–25s: Final glam result + 'Tap link in bio or comment LINK' overlay."
                ],
                scriptBody: "Bakit ka pa mai-stress sa byahe kung pwedeng pumunta sa bahay mo ang verified Lipslay beauty specialist? Safe ang booking dahil may 48-hour escrow protection. I-tap na ang link sa bio ko!",
                captionWithDisclosure: "Book \(topic) straight to your home sa UAE ✨ Link in bio: \(link) #ad #LipslayPartner #LipslayUAE",
                ctaText: "Tap my Bio-Shop link o mag-comment ng LINK!"
            )

        case .en:
            return AiViralScriptResult(
                topic: topic,
                platform: platform.rawValue,
                language: language.rawValue,
                hooks: [
                    "Stop sitting in Dubai traffic for salon appointments — watch how \(topic) comes to your door ✨",
                    "3 reasons UAE brides & busy professionals switched to verified salon-at-home specialists!",
                    "POV: Turning your living room into a 5-star beauty studio in 45 minutes."
                ],
                facelessShots: [
                    "0–3s: Close-up of sanitized beauty kit arriving at villa/apartment + bold text hook.",
                    "3–10s: Hands-only aesthetic B-roll of brushes, skincare glow, or nail prep (100% faceless).",
                    "10–18s: Over-the-shoulder phone screen selecting a Lipslay specialist & promo code.",
                    "18–25s: Final result reveal + 'Tap Link in Bio or Comment LINK' callout."
                ],
                scriptBody: "Why spend an hour in traffic when a verified Lipslay specialist comes straight to your home? Pick your exact artist, check verified reviews, and book with 48-hour escrow buyer protection. Tap my bio link or use my promo code today!",
                captionWithDisclosure: "Verified \(topic) straight to your door across the UAE ✨ Book here: \(link) #ad #LipslayPartner #LipslayUAE #SalonAtHome",
                ctaText: "Tap my Bio-Shop link or comment LINK below!"
            )
        }
    }

    private static func computeChecklistCompletionPct(
        checklist: [AcademyChecklistStep],
        completedLessonsCount: Int,
        isCertified: Bool
    ) -> Int {
        let doneSteps = checklist.filter(\.isCompleted).count
        let stepScore = Double(doneSteps) * 12.5 // up to 50%
        let lessonScore = min(30.0, Double(completedLessonsCount) * 5.0) // 6 lessons = 30%
        let certScore = isCertified ? 20.0 : 0.0 // quiz = 20%
        return min(100, Int((stepScore + lessonScore + certScore).rounded()))
    }

    private static func curatedAcademyContent(
        for language: CreatorContentLanguage,
        completedLessonIds: [String],
        isCertified: Bool,
        hasConnectedSocial: Bool,
        hasBioHandle: Bool
    ) -> CreatorAcademyResponse {
        let checklist: [AcademyChecklistStep]
        let lessons: [AcademyLesson]
        let quiz: [AcademyQuizQuestion]
        let playbooks: [AcademyPlaybook]
        let igSteps: [IgCreatorTroubleshooterStep]

        switch language {
        case .ur:
            checklist = [
                AcademyChecklistStep(id: "step-1", stepNumber: 1, title: "Social Account Connect Karein", subtitle: "TikTok ya Instagram @handle Auto-Post mein jorein.", isCompleted: hasConnectedSocial, ctaLabel: "Connect", targetAction: "autopost"),
                AcademyChecklistStep(id: "step-2", stepNumber: 2, title: "Bio-Shop & Promo Code Banayein", subtitle: "Apna lipslay.ae/partner-hub/u/@handle aur ZOYA15 code set karein.", isCompleted: hasBioHandle, ctaLabel: "Toolkit", targetAction: "toolkit"),
                AcademyChecklistStep(id: "step-3", stepNumber: 3, title: "Pehli 1-Tap Social Post Share Karein", subtitle: "Hook + #ad link copy kar ke Reel ya WhatsApp par lagayein.", isCompleted: !completedLessonIds.isEmpty, ctaLabel: "1-Tap Post", targetAction: "autopost"),
                AcademyChecklistStep(id: "step-4", stepNumber: 4, title: "✅ Certified Creator Quiz Pass Karein", subtitle: "5 asaan sawalon ka jawab de kar Certified badge kholein.", isCompleted: isCertified, ctaLabel: "Start Quiz", targetAction: "quiz")
            ]
            lessons = [
                AcademyLesson(id: "l1", number: 1, title: "Lipslay 80% Net Creator Share Kaise Kaam Karta Hai", durationLabel: "60s", summary: "Jab koi customer aapke link ya promo code se salon, bridal, shop ya Hamsafar book karta hai, 48h service completion ke baad commission seedha aapke cleared AED settlement wallet mein aata hai.", keyPoints: ["100% Free joining — koi fee nahi", "180-Day attribution cookie window", "48-Hour escrow verification ke baad IBAN payout"], proTip: "Hamesha apna Bio-Shop URL apne Instagram aur TikTok bio mein pin rakhein.", isCompleted: completedLessonIds.contains("l1")),
                AcademyLesson(id: "l2", number: 2, title: "3-Second Scroll-Stopping Hook Formula", durationLabel: "60s", summary: "Pehle 3 seconds mein problem dikhayein (jaise Dubai salon traffic) aur foran home-service solution dikhayein.", keyPoints: ["Pehle frame mein saaf text overlay lagayein", "15 se 28 seconds ki Reel sab se zyada mukammal dekhi jati hai", "Aakhir mein clear CTA bolen: 'Bio link tap karein'"], proTip: "Toolkit ke AI Script Writer se rozana 3 naye Urdu hooks nikaalein.", isCompleted: completedLessonIds.contains("l2")),
                AcademyLesson(id: "l3", number: 3, title: "Camera-Shy / Faceless Reels Se Earning", durationLabel: "60s", summary: "Aapko apna chehra dikhane ki zaroorat nahi! Aesthetic beauty kit, brushes, nails close-up aur mobile booking screen dikha kar behtareen conversions aati hain.", keyPoints: ["Hands-only B-roll + clean lighting use karein", "App par specialist selection screen record karein", "Voiceover ya trending clean audio lagayein"], proTip: "Subah ya din ki natural roshni mein 10-second clips shoot karein.", isCompleted: completedLessonIds.contains("l3")),
                AcademyLesson(id: "l4", number: 4, title: "Comment-to-DM Keyword ('LINK') Strategy", durationLabel: "60s", summary: "Viewers ko kahein ke comment mein 'LINK' likhein — comments barhne se algorithm aapki Reel ko 3x zyada logon tak pohanchata hai.", keyPoints: ["Auto-Post mein Comment-to-DM toggle ON rakhein", "Apna khud ka pehla comment pin karein", "Har reply mein apna promo code bhi likhein"], proTip: "Keyword chota aur yaad rakhne mein asaan rakhein jaise LINK ya GLAM.", isCompleted: completedLessonIds.contains("l4")),
                AcademyLesson(id: "l5", number: 5, title: "WhatsApp Communities & QR Standee Offline Power", durationLabel: "60s", summary: "UAE ladies groups, brides aur parlour mirrors par High-DPI QR Standee aur WhatsApp broadcast sab se tez high-trust bookings dete hain.", keyPoints: ["Toolkit se 960px QR poster Photos mein save karein", "Spam na karein — helpful review ke sath share karein", "Har jumeraat (Thursday) weekend glam reminder lagayein"], proTip: "Shadi season mein Mahak bridal aur Hamsafar offers zaroor share karein.", isCompleted: completedLessonIds.contains("l5")),
                AcademyLesson(id: "l6", number: 6, title: "Safe #ad Disclosure & Account Safety Rules", durationLabel: "60s", summary: "Hamesha #ad #LipslayPartner istemal karein, daily 1–2 quality posts ki cap rakhein, aur kabhi fake discount ya exaggerated claims na karein.", keyPoints: ["Auto-Post khud #ad #LipslayPartner shamil karta hai", "1–2 posts/day anti-spam cap aapke account ko mehfooz rakhti hai", "Sirf asli service features aur 48h escrow batayein"], proTip: "✨ 1-Tap Approve mode naye creators ke liye sab se behtareen start hai.", isCompleted: completedLessonIds.contains("l6"))
            ]

        case .ar:
            checklist = [
                AcademyChecklistStep(id: "step-1", stepNumber: 1, title: "ربط حساب التواصل الاجتماعي", subtitle: "اربطي حساب TikTok أو Instagram في قسم النشر التلقائي.", isCompleted: hasConnectedSocial, ctaLabel: "ربط الحساب", targetAction: "autopost"),
                AcademyChecklistStep(id: "step-2", stepNumber: 2, title: "إنشاء متجر البايو وكود الخصم", subtitle: "فعّلي رابط lipslay.ae/partner-hub/u/@handle وكودك الخاص.", isCompleted: hasBioHandle, ctaLabel: "الأدوات", targetAction: "toolkit"),
                AcademyChecklistStep(id: "step-3", stepNumber: 3, title: "مشاركة أول منشور بضغطة واحدة", subtitle: "انسخي النص الجاهز مع وسم #ad وشاركيه فوراً.", isCompleted: !completedLessonIds.isEmpty, ctaLabel: "نشر فوري", targetAction: "autopost"),
                AcademyChecklistStep(id: "step-4", stepNumber: 4, title: "اجتياز اختبار صانع المحتوى المعتمد ✅", subtitle: "أجيبي عن ٥ أسئلة سريعة للحصول على شارة الاعتماد.", isCompleted: isCertified, ctaLabel: "ابدأ الاختبار", targetAction: "quiz")
            ]
            lessons = [
                AcademyLesson(id: "l1", number: 1, title: "كيف يعمل نظام العمولات وحماية الضمان ٤٨ ساعة", durationLabel: "60s", summary: "عندما تحجز العميلة عبر رابطك أو كودك وتكتمل الخدمة، تتحرر عمولتك الصافية إلى محفظتك بالدرهم الإماراتي للسحب البنكي عبر IBAN.", keyPoints: ["انضمام مجاني بالكامل بدون أي رسوم", "ملف تعريف ارتباط لمدة ١٨٠ يوماً", "سحب مباشر إلى الحساب البنكي IBAN"], proTip: "ضعي رابط متجر البايو الخاص بك في ملف Instagram وTikTok دائماً.", isCompleted: completedLessonIds.contains("l1")),
                AcademyLesson(id: "l2", number: 2, title: "صياغة مقدمة جذابة خلال أول ٣ ثوانٍ", durationLabel: "60s", summary: "ابدئي بمشكلة يومية مثل زحمة الطريق إلى الصالون ثم اعرضي الحل المنزلي السريع عبر Lipslay.", keyPoints: ["اكتبي عنواناً واضحاً أعلى الفيديو", "الفيديوهات بين ١٥ و٢٥ ثانية تحقق أعلى إكمال", "اختمي بدعوة صريحة للضغط على رابط البايو"], proTip: "استخدمي كاتب النصوص بالذكاء الاصطناعي لتوليد مقدمات عربية جاهزة.", isCompleted: completedLessonIds.contains("l2")),
                AcademyLesson(id: "l3", number: 3, title: "تصوير ريلز احترافي بدون إظهار الوجه", durationLabel: "60s", summary: "يمكنك تحقيق حجوزات ممتازة عبر تصوير أدوات التجميل والأظافر وشاشة التطبيق فقط دون الحاجة للظهور أمام الكاميرا.", keyPoints: ["تصوير لقطات قريبة لليدين والأدوات", "عرض خطوات اختيار الخبيرة داخل التطبيق", "إضاءة طبيعية ناعمة وصوت واضح"], proTip: "ركّزي على نظافة وتعقيم الأدوات لأنها تهم عميلات المنازل في الإمارات.", isCompleted: completedLessonIds.contains("l3")),
                AcademyLesson(id: "l4", number: 4, title: "مضاعفة التفاعل عبر كلمة LINK في التعليقات", durationLabel: "60s", summary: "اطلبي من المتابعات كتابة كلمة LINK في التعليقات ليرتفع وصول الفيديو تلقائياً في خوارزميات المنصات.", keyPoints: ["تفعيل الرد التلقائي على التعليقات في Auto-Post", "تثبيت أول تعليق يحتوي على كودك", "إرسال الرابط المباشر في الرسائل"], proTip: "أجيبي بسرعة على أول ٥ تعليقات لتحفيز انتشار الريلز.", isCompleted: completedLessonIds.contains("l4")),
                AcademyLesson(id: "l5", number: 5, title: "التسويق الذكي عبر واتساب وبطاقة QR الرقمية", durationLabel: "60s", summary: "مشاركة توصيتك الصادقة في مجموعات العائلة والصديقات أو عبر بطاقة QR عالية الدقة يحقق أعلى نسبة تحويل.", keyPoints: ["حفظ ملصق QR بدقة 960px في الصور", "المشاركة قبل عطلة نهاية الأسبوع والمناسبات", "تجنب الإزعاج والتركيز على الفائدة الحقيقية"], proTip: "يوم الخميس هو أفضل وقت لنشر عروض الصالون المنزلي لعطلة نهاية الأسبوع.", isCompleted: completedLessonIds.contains("l5")),
                AcademyLesson(id: "l6", number: 6, title: "قواعد الإفصاح الإعلاني #ad وحماية الحساب", durationLabel: "60s", summary: "التزمي دائماً بوسم #ad #LipslayPartner والحد اليومي الآمن (١ إلى ٢ منشور يومياً) للحفاظ على ثقة الجمهور وسلامة حسابك.", keyPoints: ["النظام يضيف #ad #LipslayPartner تلقائياً", "سقف ١–٢ منشور يومياً يمنع تقييد الحساب", "عرض مزايا الخدمة الحقيقية بكل شفافية"], proTip: "وضع الموافقة بضغطة واحدة هو الخيار الأمثل للتحكم الكامل بجودة منشوراتك.", isCompleted: completedLessonIds.contains("l6"))
            ]

        case .tl:
            checklist = [
                AcademyChecklistStep(id: "step-1", stepNumber: 1, title: "I-link ang Social Account", subtitle: "Ikonekta ang TikTok o Instagram @handle sa Auto-Post.", isCompleted: hasConnectedSocial, ctaLabel: "Connect", targetAction: "autopost"),
                AcademyChecklistStep(id: "step-2", stepNumber: 2, title: "I-setup ang Bio-Shop & Promo Code", subtitle: "Gawin ang lipslay.ae/partner-hub/u/@handle at custom code.", isCompleted: hasBioHandle, ctaLabel: "Toolkit", targetAction: "toolkit"),
                AcademyChecklistStep(id: "step-3", stepNumber: 3, title: "Mag-share ng Unang 1-Tap Post", subtitle: "Kopyahin ang Hook + #ad link at i-post sa Reels o WhatsApp.", isCompleted: !completedLessonIds.isEmpty, ctaLabel: "1-Tap Post", targetAction: "autopost"),
                AcademyChecklistStep(id: "step-4", stepNumber: 4, title: "Ipasa ang ✅ Certified Creator Quiz", subtitle: "Sagutan ang 5 tanong para ma-unlock ang Certified badge.", isCompleted: isCertified, ctaLabel: "Take Quiz", targetAction: "quiz")
            ]
            lessons = [
                AcademyLesson(id: "l1", number: 1, title: "Paano Gumagana ang 80% Creator Share & 48h Escrow", durationLabel: "60s", summary: "Kapag nag-book ang client gamit ang link o promo code mo, papasok ang commission sa AED wallet mo pagkatapos ng 48h escrow verification.", keyPoints: ["100% Free sumali — walang bayad", "180-Day cookie tracking window", "Direct IBAN bank payout"], proTip: "Ilagay agad ang Bio-Shop URL mo sa TikTok at Instagram profile.", isCompleted: completedLessonIds.contains("l1")),
                AcademyLesson(id: "l2", number: 2, title: "3-Second Viral Hook Formula sa UAE", durationLabel: "60s", summary: "Ipakita agad sa unang 3 segundo ang solusyon: home salon service na walang traffic sa Dubai at Sharjah.", keyPoints: ["Maglagay ng malinaw na text hook sa taas", "Panatilihing 15–25s ang video para mataas ang watch time", "Sabihin sa dulo: 'Tap link in bio!'"], proTip: "Gamitin ang AI Script Writer para sa instant hooks.", isCompleted: completedLessonIds.contains("l2")),
                AcademyLesson(id: "l3", number: 3, title: "Faceless Reels Guide para sa Camera-Shy", durationLabel: "60s", summary: "Hindi kailangang magpakita ng mukha! Close-up ng beauty kit, nails/hair prep, at app screen ay sapat na para maka-convert.", keyPoints: ["Hands-only aesthetic clips", "I-record ang pagpili ng specialist sa app", "Gumamit ng maliwanag na natural light"], proTip: "Gustong-gusto ng clients makita ang malinis at sanitized na beauty kit.", isCompleted: completedLessonIds.contains("l3")),
                AcademyLesson(id: "l4", number: 4, title: "Comment-to-DM Keyword ('LINK') Booster", durationLabel: "60s", summary: "Sabihin sa viewers na mag-comment ng 'LINK' para dumami ang engagement at i-push ng algorithm ang Reel mo.", keyPoints: ["I-on ang Comment-to-DM toggle sa Auto-Post", "I-pin ang sarili mong comment na may promo code", "Mag-reply agad sa unang comments"], proTip: "Mas maikli ang keyword gaya ng LINK, mas maraming nagko-comment.", isCompleted: completedLessonIds.contains("l4")),
                AcademyLesson(id: "l5", number: 5, title: "WhatsApp Broadcast & Smart QR Standee", durationLabel: "60s", summary: "I-share ang High-DPI QR Standee at personal recommendation sa mga kaibigan at community groups.", keyPoints: ["I-save ang 960px QR card sa Photos", "Mag-share tuwing Huwebes bago mag-weekend", "Maging helpful at authentic sa pag-share"], proTip: "Mataas ang demand ng home salon tuwing Huwebes at Biyernes sa UAE.", isCompleted: completedLessonIds.contains("l5")),
                AcademyLesson(id: "l6", number: 6, title: "#ad Disclosure & Account Safety Cap", durationLabel: "60s", summary: "Palaging isama ang #ad #LipslayPartner at sundin ang 1–2 posts/day cap para ligtas at trusted ang creator account mo.", keyPoints: ["Automatic kasama ang #ad #LipslayPartner", "1–2 posts/day safety cap laban sa spam", "Totoong benepisyo lang ang i-promote"], proTip: "Gamitin ang ✨ 1-Tap Approve mode para ma-review mo muna bawat post.", isCompleted: completedLessonIds.contains("l6"))
            ]

        case .en:
            checklist = [
                AcademyChecklistStep(id: "step-1", stepNumber: 1, title: "Connect a Social Creator Account", subtitle: "Link TikTok, Instagram, Facebook, or YouTube in Auto-Post.", isCompleted: hasConnectedSocial, ctaLabel: "Connect", targetAction: "autopost"),
                AcademyChecklistStep(id: "step-2", stepNumber: 2, title: "Launch Your @handle Bio-Shop & Code", subtitle: "Activate lipslay.ae/partner-hub/u/@handle and your vanity code.", isCompleted: hasBioHandle, ctaLabel: "Toolkit", targetAction: "toolkit"),
                AcademyChecklistStep(id: "step-3", stepNumber: 3, title: "Share Your First 1-Tap Social Post", subtitle: "Generate a localized hook + #ad shortlink and share to Reels.", isCompleted: !completedLessonIds.isEmpty, ctaLabel: "1-Tap Post", targetAction: "autopost"),
                AcademyChecklistStep(id: "step-4", stepNumber: 4, title: "Pass the ✅ Certified Creator Quiz", subtitle: "Complete 5 quick questions to unlock your Certified Creator badge.", isCompleted: isCertified, ctaLabel: "Take Quiz", targetAction: "quiz")
            ]
            lessons = [
                AcademyLesson(id: "l1", number: 1, title: "How 80% Net Creator Share & 48h Escrow Work", durationLabel: "60s", summary: "Whenever a client books a salon specialist, bridal package, shop item, or Hamsafar membership through your link or vanity code, your commission clears into your AED Wallet after the 48-hour escrow window.", keyPoints: ["100% Free to join — zero creator fees", "180-Day attribution cookie across web & app", "Direct UAE & international IBAN bank payouts"], proTip: "Pin your Bio-Shop URL in your Instagram and TikTok bio on day one.", isCompleted: completedLessonIds.contains("l1")),
                AcademyLesson(id: "l2", number: 2, title: "The 3-Second UAE Scroll-Stopping Hook", durationLabel: "60s", summary: "Call out a real daily friction (Dubai traffic or last-minute party prep) in the first 3 seconds, then show how Lipslay brings verified specialists home.", keyPoints: ["Place high-contrast text in the center-top safe zone", "Keep Reels 15–26 seconds for maximum completion rate", "Close with one clear action: 'Tap my bio link or comment LINK'"], proTip: "Use the AI Script Writer in Toolkit to generate 3 fresh hooks before filming.", isCompleted: completedLessonIds.contains("l2")),
                AcademyLesson(id: "l3", number: 3, title: "Faceless Reels Blueprint for Camera-Shy Creators", durationLabel: "60s", summary: "You never need to appear on camera to succeed. Hands-only beauty prep, kit unboxing, and phone booking screen recordings convert exceptionally well.", keyPoints: ["Film sanitized kit arrival + brush/skincare close-ups", "Record 5 seconds of choosing a verified specialist in-app", "Pair with crisp voiceover or clean trending background audio"], proTip: "Natural window lighting boosts trust on beauty & skincare clips.", isCompleted: completedLessonIds.contains("l3")),
                AcademyLesson(id: "l4", number: 4, title: "Comment-to-DM Keyword ('LINK') Multiplier", durationLabel: "60s", summary: "Asking viewers to comment 'LINK' signals high engagement to TikTok and Instagram Reels algorithms while delivering direct booking links to warm leads.", keyPoints: ["Enable Comment-to-DM Keyword inside Auto-Post settings", "Pin your own first comment featuring your vanity promo code", "Reply warmly to early commenters to spark momentum"], proTip: "Single-word triggers like LINK or GLAM get 2x more comments.", isCompleted: completedLessonIds.contains("l4")),
                AcademyLesson(id: "l5", number: 5, title: "WhatsApp Broadcasts & Print QR Standee Strategy", durationLabel: "60s", summary: "Offline QR standees at events/salons and helpful WhatsApp recommendations in local community circles drive the highest booking conversion rates.", keyPoints: ["Save your 960px High-DPI QR Standee from Toolkit to Photos", "Share weekend salon reminders on Thursday afternoons", "Lead with genuine personal recommendations, never spam"], proTip: "Bridal & weekend blowdry slots have the highest average order value.", isCompleted: completedLessonIds.contains("l5")),
                AcademyLesson(id: "l6", number: 6, title: "Compliant #ad Disclosure & Anti-Spam Account Safety", durationLabel: "60s", summary: "Always keep #ad #LipslayPartner in captions and respect the 1–2 posts/day cap so your social accounts stay healthy and compliant.", keyPoints: ["Auto-Post automatically includes #ad #LipslayPartner", "1–2 posts/day cap protects organic reach on every platform", "Share honest service perks & 48h buyer protection — zero hype"], proTip: "Start with ✨ 1-Tap Approve mode so you review every post before it goes live.", isCompleted: completedLessonIds.contains("l6"))
            ]
        }

        quiz = [
            AcademyQuizQuestion(
                id: "q1",
                number: 1,
                question: "How long is Lipslay's creator attribution cookie window after a follower taps your link?",
                options: ["24 Hours", "7 Days", "180 Days", "30 Minutes"],
                correctIndex: 2,
                explanation: "Lipslay credits your wallet for verified bookings made within 180 days of clicking your link!"
            ),
            AcademyQuizQuestion(
                id: "q2",
                number: 2,
                question: "Which disclosure hashtag pair should appear on promotional creator posts?",
                options: ["#ad #LipslayPartner", "No hashtags needed", "#secretlink", "#untaggedpost"],
                correctIndex: 0,
                explanation: "Transparent #ad #LipslayPartner disclosure keeps you 100% compliant with UAE, FTC & platform rules."
            ),
            AcademyQuizQuestion(
                id: "q3",
                number: 3,
                question: "What is the recommended daily Auto-Post cap per social account to protect organic reach?",
                options: ["25 posts/day", "1–2 posts/day", "50 posts/day", "100 posts/day"],
                correctIndex: 1,
                explanation: "Posting 1–2 high-quality niche videos per day maximizes reach and prevents platform spam flags."
            ),
            AcademyQuizQuestion(
                id: "q4",
                number: 4,
                question: "Do you have to show your face on camera to earn creator commissions?",
                options: [
                    "Yes, face camera is mandatory",
                    "No — faceless B-roll, app screen clips & Bio-Shop links work great",
                    "Only paid ads are allowed",
                    "Only desktop websites are allowed"
                ],
                correctIndex: 1,
                explanation: "Faceless hands-only beauty B-roll + phone booking walkthroughs are among the top-converting formats!"
            ),
            AcademyQuizQuestion(
                id: "q5",
                number: 5,
                question: "When does an attributed booking commission move from Escrow to Cleared Settlement Balance?",
                options: [
                    "After the 48-hour post-service escrow verification window",
                    "Before the customer books",
                    "Only once a year",
                    "Creators must pay a fee first"
                ],
                correctIndex: 0,
                explanation: "Joining & IBAN bank settlement are 100% free; commissions clear automatically after the 48h service verification window."
            )
        ]

        playbooks = [
            AcademyPlaybook(
                id: "pb-weekend-glam",
                title: "Thursday Weekend Salon Rush",
                channelBadge: "WhatsApp & IG Story",
                scenario: "Best posted Thursday 2 PM – 7 PM for Dubai & Sharjah weekend bookings.",
                copyPasteScript: "Weekend plans in Dubai/Sharjah? ✨ Skip salon traffic and book a verified Lipslay hair, nails, or makeup specialist straight to your home! 48h escrow buyer safety: https://lipslay.ae/partner-hub/r/PARTNER #ad #LipslayPartner"
            ),
            AcademyPlaybook(
                id: "pb-comment-dm",
                title: "Viral Reel Pinned Comment + DM Reply",
                channelBadge: "TikTok & IG Reels",
                scenario: "Pin under your Reel and use as your instant DM reply when viewers comment LINK.",
                copyPasteScript: "Here is the verified Lipslay home-booking link you asked for ✨ Tap to pick your specialist & time slot (48h escrow protected): https://lipslay.ae/partner-hub/r/PARTNER #ad #LipslayPartner"
            ),
            AcademyPlaybook(
                id: "pb-hamsafar-family",
                title: "Hamsafar Respectful Family Introduction",
                channelBadge: "YouTube & Facebook",
                scenario: "High-trust worldwide matrimony referral for UAE, UK, PK & global families.",
                copyPasteScript: "Looking for a respectful, verified matrimony platform for your family? Explore Hamsafar Royal Matrimony worldwide here: https://lipslay.ae/partner-hub/r/PARTNER?offer=proj%3Ahamsafar #ad #LipslayPartner #Hamsafar"
            )
        ]

        igSteps = [
            IgCreatorTroubleshooterStep(
                stepNumber: 1,
                title: "Open Instagram Profile -> Menu (☰)",
                instruction: "Tap the top-right 3-line menu on your Instagram profile and choose 'Account type and tools'.",
                systemIcon: "line.3.horizontal"
            ),
            IgCreatorTroubleshooterStep(
                stepNumber: 2,
                title: "Tap 'Switch to Professional Account'",
                instruction: "Select 'Creator' (best for influencers, bloggers & faceless Reel pages) — it is 100% free on Instagram.",
                systemIcon: "person.crop.circle.badge.checkmark"
            ),
            IgCreatorTroubleshooterStep(
                stepNumber: 3,
                title: "Pick Your Niche Category (Beauty / Lifestyle)",
                instruction: "Choose 'Digital Creator' or 'Beauty, Cosmetic & Personal Care' and enable public profile visibility.",
                systemIcon: "sparkles"
            ),
            IgCreatorTroubleshooterStep(
                stepNumber: 4,
                title: "Link in Lipslay Auto-Post & Paste Bio-Shop URL",
                instruction: "Return to Lipslay Studio -> Auto-Post, connect your @handle, and add your lipslay.ae/partner-hub/u/@handle link to your IG bio!",
                systemIcon: "link.badge.plus"
            )
        ]

        let pct = computeChecklistCompletionPct(
            checklist: checklist,
            completedLessonsCount: completedLessonIds.count,
            isCertified: isCertified
        )

        return CreatorAcademyResponse(
            language: language.rawValue,
            completionPct: pct,
            isCertifiedCreator: isCertified,
            checklist: checklist,
            completedLessonIds: completedLessonIds,
            lessons: lessons,
            quizQuestions: quiz,
            playbooks: playbooks,
            igTroubleshooterSteps: igSteps
        )
    }

    private static func welcomeCoachPrompt(for language: CreatorContentLanguage) -> String {
        switch language {
        case .ur:
            return "Assalam-o-Alaikum! 👋 Main aapka 24/7 Lipslay AI Marketing Coach hoon. Mujh se viral Reel hooks, faceless video ideas, ya pehli booking lene ka tariqa poochein!"
        case .ar:
            return "أهلاً بك! 👋 أنا مدرب التسويق الذكي على مدار الساعة في Lipslay. اسأليني عن أفضل مقدمات الريلز، الأفكار بدون إظهار الوجه، أو كيفية تحقيق أول حجز!"
        case .tl:
            return "Mabuhay! 👋 Ako ang iyong 24/7 Lipslay AI Marketing Coach. Magtanong tungkol sa viral Reel hooks, faceless content ideas, o paano makuha ang unang booking mo!"
        case .en:
            return "Hi Creator! 👋 I'm your 24/7 Lipslay AI Marketing Coach. Ask me for viral Reel hooks, faceless video ideas, Instagram Creator setup, or how to land your first booking today!"
        }
    }

    static func defaultCoachSuggestions(for language: CreatorContentLanguage) -> [String] {
        switch language {
        case .ur:
            return [
                "Pehli booking 24 ghante mein kaise lein?",
                "Bina chehra dikhaye (Faceless) Reel idea dein",
                "Dubai bridal makeup ke 3 hooks likhein"
            ]
        case .ar:
            return [
                "كيف أحصل على أول حجز خلال ٢٤ ساعة؟",
                "أعطني فكرة ريلز بدون إظهار الوجه",
                "اكتب ٣ مقدمات لعروض الصالون المنزلي في دبي"
            ]
        case .tl:
            return [
                "Paano makakuha ng unang booking ngayong linggo?",
                "Bigyan mo ako ng faceless TikTok Reel idea",
                "3 hooks para sa Dubai salon-at-home"
            ]
        case .en:
            return [
                "How do I get my first booking in 24 hours?",
                "Give me a camera-shy faceless Reel script",
                "Write 3 TikTok hooks for Dubai home salon"
            ]
        }
    }

    private static func localAiCoachFallback(
        question: String,
        language: CreatorContentLanguage,
        context: String
    ) -> String {
        switch language {
        case .ur:
            return "Behtareen sawal! 🚀 Aaj ka 3-step plan:\n1) Studio -> Toolkit mein apna @handle Bio-Shop URL aur Promo Code active karein.\n2) Auto-Post -> Gear 1 se '\(question.prefix(36))' ke mutabiq Urdu Hook + #ad link copy karein.\n3) 18-second faceless beauty/app clip TikTok & IG Reels par post karein aur pehle comment mein 'Comment LINK' pin karein!"
        case .ar:
            return "خطة عملية ممتازة! 🚀 اتبعي هذه الخطوات الثلاث اليوم:\n١) فعّلي رابط متجر البايو @handle وكودك الخاص من قسم الأدوات.\n٢) انسخي النص الجاهز مع وسم #ad من قسم النشر الفوري.\n٣) انشري فيديو قصير (١٨ ثانية) يوضح سهولة الحجز المنزلي وثبّتي تعليق كلمة LINK لزيادة الوصول!"
        case .tl:
            return "Magandang tanong! 🚀 Narito ang 3-step action plan mo ngayon:\n1) I-activate ang @handle Bio-Shop at Promo Code mo sa Studio -> Toolkit.\n2) Gamitin ang Gear 1 1-Tap Social Post para kopyahin ang Hook + #ad link.\n3) Mag-post ng 18s faceless Reel at i-pin ang 'Comment LINK' para dumami ang clicks!"
        case .en:
            return "Great question! 🚀 Here is your fastest 3-step playbook (\(context)):\n1) Activate your @handle Bio-Shop (`lipslay.ae/partner-hub/u/yourname`) and Named Promo Code in Studio -> Toolkit.\n2) Use Gear 1 (`⚡ 1-Tap Instant Social Post`) to copy a localized Hook + `#ad #LipslayPartner` tracking link.\n3) Post an 18–24s faceless Reel showing the booking convenience and pin a comment saying 'Comment LINK for verified home salon booking!'"
        }
    }

    // MARK: - Curated Phase 6 Starter Rules & Multi-Live Defaults

    static let curatedStarterCommentDmRules: [CommentDmRule] = [
        CommentDmRule(
            id: "rule:ig-book-salon",
            name: "IG Reels & Live — Salon BOOK / PRICE Auto-DM",
            platform: CommentDmChannel.instagram.rawValue,
            triggerScope: "reels_posts_and_live",
            keywords: ["BOOK", "PRICE", "LINK", "GLAM"],
            publicReplyVariants: [
                "Just sent the verified home-salon booking link & VIP code to your DMs! ✨",
                "Check your inbox love — sent you the direct Lipslay specialist slot link! 💌",
                "Sent! Tap the link in your DMs for 48h escrow home salon booking ✨"
            ],
            dmMessageTemplate: "Hi! 👋 Here is the verified Lipslay home-salon booking link + VIP code: https://lipslay.ae/partner-hub/r/PARTNER — or reply with your WhatsApp number & preferred time and our concierge will book it for you! #ad #LipslayPartner",
            followFirstGate: true,
            followGatePrompt: "Tap Follow first so Instagram unlocks your VIP promo code & instant booking link! ✨",
            autoCaptureQuickLead: true,
            offerRef: "proj:lipslay-beauty-spa",
            isActive: true,
            triggersCount: 0,
            dmsSentCount: 0,
            capturedLeadsCount: 0
        ),
        CommentDmRule(
            id: "rule:tiktok-live-spa",
            name: "TikTok & Live — Spa & Bridal VIP Slot DM",
            platform: CommentDmChannel.tiktok.rawValue,
            triggerScope: "reels_posts_and_live",
            keywords: ["SPA", "BRIDAL", "SLOT"],
            publicReplyVariants: [
                "Sent your VIP spa & bridal slot link in DMs! ✨",
                "Check your TikTok inbox — just shared the verified Lipslay booking link! 💆‍♀️"
            ],
            dmMessageTemplate: "Welcome! ✨ Book your verified Lipslay spa or bridal specialist at home here: https://lipslay.ae/partner-hub/r/PARTNER — or drop your UAE mobile number here for assisted booking! #ad #LipslayPartner",
            followFirstGate: false,
            followGatePrompt: "Follow first to receive your instant VIP slot link!",
            autoCaptureQuickLead: true,
            offerRef: "proj:lipslay-beauty-spa",
            isActive: true,
            triggersCount: 0,
            dmsSentCount: 0,
            capturedLeadsCount: 0
        )
    ]

    static func defaultLiveDestinations() -> [LiveStreamDestination] {
        LiveDestinationPlatform.allCases.map { platform in
            LiveStreamDestination(
                id: "dest:\(platform.rawValue)",
                platform: platform.rawValue,
                label: platform.label,
                isEnabled: platform == .lipslayLive,
                isConfigured: platform == .lipslayLive,
                rtmpServerUrl: platform.defaultRtmpServerPlaceholder,
                streamKeyMasked: platform == .lipslayLive ? "Native Cloud Bridge" : "",
                statusLabel: platform == .lipslayLive ? "FREE Native Ready" : "Standby"
            )
        }
    }

    static func mergeLiveDestinationsWithDefaults(_ incoming: [LiveStreamDestination]) -> [LiveStreamDestination] {
        LiveDestinationPlatform.allCases.map { platform in
            if let existing = incoming.first(where: { $0.platformEnum == platform }) {
                return existing
            }
            return LiveStreamDestination(
                id: "dest:\(platform.rawValue)",
                platform: platform.rawValue,
                label: platform.label,
                isEnabled: platform == .lipslayLive,
                isConfigured: platform == .lipslayLive,
                rtmpServerUrl: platform.defaultRtmpServerPlaceholder,
                streamKeyMasked: platform == .lipslayLive ? "Native Cloud Bridge" : "",
                statusLabel: platform == .lipslayLive ? "FREE Native Ready" : "Standby"
            )
        }
    }

    static func defaultLiveSession(partnerCode: String?) -> LiveShoppingSession {
        return LiveShoppingSession(
            id: "",
            sessionSlug: "",
            title: "UAE Salon-at-Home & Bridal Glam Live Showcase",
            broadcastMode: LiveBroadcastMode.cameraRtmp.rawValue,
            status: "draft",
            pinnedOfferRef: "proj:lipslay-beauty-spa",
            pinnedOfferTitle: "Lipslay At-Home Salon & Bridal Specialists",
            flashPromoBanner: "⚡ LIVE PERK: Comment BOOK or tap Pinned Offer for 48h Escrow VIP Slot!",
            ingestRtmpServer: LiveShoppingSession.canonicalIngestRtmpServer,
            ingestStreamKey: "",
            hasStreamKey: false,
            maskedStreamKey: "",
            shareLiveUrl: "",
            concurrentViewers: 0,
            liveClicks: 0,
            liveOrders: 0,
            estimatedCommissionAed: 0.0,
            chatMessages: []
        )
    }
}
