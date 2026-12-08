import Foundation

/// Structured API error surfacing Laravel validation, HTTP status, and monthly SaaS quota-exceeded flags cleanly to SwiftUI.
struct PartnerApiError: LocalizedError, Sendable {
    let statusCode: Int
    let message: String
    var quotaExceeded: Bool = false
    var quotaMetric: String? = nil
    var suggestedPlanCode: String? = nil

    var errorDescription: String? { message }

    var isUnauthorized: Bool { statusCode == 401 }
}

struct OpenedDirectChatResult: Sendable {
    let conversation: MessengerConversation
    let initialMessages: [MessengerMessage]
}

typealias PartnerHubAPIClient = PartnerHubApiClient

/// Concurrency-safe `actor` networking client for Lipslay Partner Hub (`/api/v1/universal/partner-network` + Canonical `/api/v1/chat` & `/api/v1/messenger` Bridge).
actor PartnerHubApiClient {
    static let shared = PartnerHubApiClient()

    private let session: URLSession
    private let keychain: KeychainService
    private let baseURLString: String

    private static let blockedSyntheticPeerNames: [String] = [
        "walk-in customer",
        "captain driver e2e",
        "mudasir e2e",
        "free caller nonbuyer",
        "lock113 sync customer",
        "test customer",
        "verification client"
    ]

    init(
        baseURLOverride: String? = nil,
        keychain: KeychainService = .shared
    ) {
        self.keychain = keychain

        let configuredBase: String
        if let override = baseURLOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
            configuredBase = override
        } else if let plistBase = Bundle.main.object(forInfoDictionaryKey: "API_BASE_URL") as? String,
                  !plistBase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            configuredBase = plistBase.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            configuredBase = "https://lipslay.ae"
        }
        let sanitizedBase = Self.sanitizePublicUrl(configuredBase)
        self.baseURLString = (sanitizedBase.isEmpty ? "https://lipslay.ae" : sanitizedBase)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 45
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config)
    }

    // MARK: - Public URL Sanitizer & Production HTTPS ATS Enforcement

    nonisolated static func isLocalOrDevHost(_ rawHost: String) -> Bool {
        let host = rawHost.lowercased()
        return host == "partner.lipslaycom.test"
            || host == "lipslaycom.test"
            || host == "localhost"
            || host == "127.0.0.1"
            || host == "0.0.0.0"
            || host.hasSuffix(".test")
            || host.hasSuffix(".local")
            || host.hasPrefix("192.168.")
            || host.hasPrefix("10.")
    }

    /// Rewrites any leaked local/dev origins (`http://partner.lipslaycom.test/...`, `http://localhost/...`, `http://127.0.0.1/...`, `*.test`, `*.local`) or plain `http://` links to production `https://lipslay.ae/...` in Release builds, while preserving local dev hosts in `#if DEBUG` (`AGENTS.md` Rule #3).
    nonisolated static func sanitizePublicUrl(_ raw: String) -> String {
        let trimmed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\/", with: "/")
        guard !trimmed.isEmpty else { return "" }

        let lower = trimmed.lowercased()
        if lower == "null" || lower == "<null>" || lower == "nil" || lower == "undefined" || lower == "none" {
            return ""
        }

        let candidate: String
        if trimmed.hasPrefix("//") {
            candidate = "https:\(trimmed)"
        } else if trimmed.hasPrefix("/") {
            #if DEBUG
            if let plistBase = Bundle.main.object(forInfoDictionaryKey: "API_BASE_URL") as? String {
                let cleanBase = plistBase.trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                if !cleanBase.isEmpty {
                    candidate = "\(cleanBase)\(trimmed)"
                } else {
                    candidate = "https://lipslay.ae\(trimmed)"
                }
            } else {
                candidate = "https://lipslay.ae\(trimmed)"
            }
            #else
            candidate = "https://lipslay.ae\(trimmed)"
            #endif
        } else {
            candidate = trimmed
        }

        guard var components = URLComponents(string: candidate)
            ?? candidate.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap({ URLComponents(string: $0) }) else {
            return candidate
        }

        if let host = components.host?.lowercased() {
            let localDev = isLocalOrDevHost(host)

            #if DEBUG
            if !localDev && components.scheme?.lowercased() == "http" {
                components.scheme = "https"
            }
            #else
            if localDev {
                components.scheme = "https"
                components.host = "lipslay.ae"
                components.port = nil
            } else if components.scheme?.lowercased() == "http" {
                components.scheme = "https"
            }
            #endif
        }

        return components.string ?? candidate
    }

    // MARK: - 1. Marketplace Catalog (`GET /marketplace?category=...&search=...`)

    func fetchMarketplace(category: PartnerCategory = .all, search: String? = nil) async throws -> MarketplaceResponse {
        var query: [URLQueryItem] = []
        if category != .all {
            query.append(URLQueryItem(name: "category", value: category.rawValue))
        }
        if let search = search?.trimmingCharacters(in: .whitespacesAndNewlines), !search.isEmpty {
            query.append(URLQueryItem(name: "search", value: search))
        }
        return try await send(
            method: "GET",
            path: "/api/v1/universal/partner-network/marketplace",
            queryItems: query
        )
    }

    // MARK: - 2. Link Studio (`POST /generate-link`)

    func generateLink(_ payload: GenerateLinkRequest) async throws -> GeneratedLinkResponse {
        let body = try JSONEncoder().encode(payload)
        var response: GeneratedLinkResponse = try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/generate-link",
            bodyData: body
        )
        response.link.shortUrl = Self.sanitizePublicUrl(response.link.shortUrl)
        response.link.goShortUrl = Self.sanitizePublicUrl(response.link.goShortUrl)
        response.link.destinationUrl = Self.sanitizePublicUrl(response.link.destinationUrl)
        response.savedLinks = response.savedLinks.map { item in
            var copy = item
            copy.shortUrl = Self.sanitizePublicUrl(copy.shortUrl)
            copy.goShortUrl = Self.sanitizePublicUrl(copy.goShortUrl)
            copy.destinationUrl = Self.sanitizePublicUrl(copy.destinationUrl)
            return copy
        }
        return response
    }

    // MARK: - 3. Funnel & Sub-ID Analytics (`GET /analytics?period=7d|30d|all`)

    func fetchAnalytics(period: AnalyticsPeriod = .thirtyDays) async throws -> PartnerAnalyticsResponse {
        let query = [URLQueryItem(name: "period", value: period.rawValue)]
        return try await send(
            method: "GET",
            path: "/api/v1/universal/partner-network/analytics",
            queryItems: query
        )
    }

    // MARK: - 4. Expert Boost (`GET & POST /expert-boost`)

    func fetchExpertBoost() async throws -> ExpertBoostState {
        try await send(
            method: "GET",
            path: "/api/v1/universal/partner-network/expert-boost"
        )
    }

    func updateExpertBoost(
        isEnabled: Bool,
        commissionPct: Double,
        headline: String,
        avgBookingValueAed: Double,
        autoSyncReels: Bool
    ) async throws -> ExpertBoostState {
        let clampedPct = min(25.0, max(5.0, (commissionPct * 2.0).rounded() / 2.0))
        let clampedAvg = min(10_000.0, max(50.0, avgBookingValueAed.rounded()))
        let cleanHeadline = headline.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload = ExpertBoostUpdateRequest(
            isEnabled: isEnabled,
            commissionPct: clampedPct,
            headline: cleanHeadline.isEmpty ? "Verified Home Salon & Spa Specialist" : cleanHeadline,
            avgBookingValueAed: clampedAvg,
            autoSyncReels: autoSyncReels
        )
        let body = try JSONEncoder().encode(payload)
        return try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/expert-boost",
            bodyData: body
        )
    }

    // MARK: - 5. Unified Multi-Project Wallet & Loyalty Vault (`GET /wallet-summary`)

    func fetchWalletSummary() async throws -> WalletSummaryResponse {
        try await send(
            method: "GET",
            path: "/api/v1/universal/partner-network/wallet-summary"
        )
    }

    // MARK: - 6. IBAN / Bank Settlement (`POST /withdraw`)

    func requestWithdrawal(_ payload: WithdrawalRequest) async throws -> WithdrawalResponse {
        let body = try JSONEncoder().encode(payload)
        return try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/withdraw",
            bodyData: body
        )
    }

    // MARK: - 7. Apple Guideline 5.1.1(v) In-App Account Deletion

    func requestAccountDeletion(reason: String = "User initiated in-app account deletion on iOS") async throws -> ActionMessageResponse {
        let dict: [String: Any] = [
            "reason": reason,
            "platform": "ios",
            "confirm_delete": true,
            "revoke_current_token": true
        ]
        let body = try JSONSerialization.data(withJSONObject: dict)
        return try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/account/delete-request",
            bodyData: body
        )
    }

    // MARK: - 7B. Creator Social Post Monetization (`GET /creator-campaigns`, `GET & POST /creator-posts`)

    func fetchCreatorCampaigns(offerId: String? = nil) async throws -> CreatorCampaignsResponse {
        var query: [URLQueryItem] = []
        if let cleanOffer = PartnerURLNormalizer.cleanNonNullString(offerId) {
            query.append(URLQueryItem(name: "offer_id", value: cleanOffer))
        }
        return try await send(
            method: "GET",
            path: "/api/v1/universal/partner-network/creator-campaigns",
            queryItems: query
        )
    }

    func fetchCreatorPosts() async throws -> CreatorPostsResponse {
        try await send(
            method: "GET",
            path: "/api/v1/universal/partner-network/creator-posts"
        )
    }

    func submitCreatorPost(_ payload: SubmitCreatorPostRequest) async throws -> SubmitCreatorPostResponse {
        let body = try JSONEncoder().encode(payload)
        return try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/creator-posts",
            bodyData: body
        )
    }

    // MARK: - 7C. 1-Click Social Linking & Auto-Post (`TikTok, Instagram, Facebook, YouTube, Pinterest`)

    func fetchSocialAutoPost() async throws -> SocialAutoPostDashboardResponse {
        try await send(
            method: "GET",
            path: "/api/v1/universal/partner-network/social-autopost"
        )
    }

    func fetchSocialOAuthUrl(platform: String) async throws -> SocialOAuthUrlResponse {
        let payload = SocialOAuthUrlRequest(
            platform: platform.lowercased(),
            mobileRedirect: "lipslaypartner://oauth-callback"
        )
        let body = try JSONEncoder().encode(payload)
        var response: SocialOAuthUrlResponse = try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/social-accounts/oauth-url",
            bodyData: body
        )
        if let rawAuth = response.authUrl {
            let cleanAuth = Self.sanitizePublicUrl(rawAuth)
            response.authUrl = cleanAuth.isEmpty ? nil : cleanAuth
        }
        return response
    }

    func connectSocialAccount(_ payload: ConnectSocialAccountRequest) async throws -> ConnectSocialAccountResponse {
        let body = try JSONEncoder().encode(payload)
        return try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/social-accounts/connect",
            bodyData: body
        )
    }

    func updateSocialAccountSettings(
        accountId: String,
        payload: SocialAccountSettingsRequest
    ) async throws -> ConnectSocialAccountResponse {
        let safeId = accountId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? accountId
        let body = try JSONEncoder().encode(payload)
        return try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/social-accounts/\(safeId)/settings",
            bodyData: body
        )
    }

    func disconnectSocialAccount(accountId: String) async throws -> ActionMessageResponse {
        let safeId = accountId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? accountId
        return try await send(
            method: "DELETE",
            path: "/api/v1/universal/partner-network/social-accounts/\(safeId)"
        )
    }

    func generateAutoPost(_ payload: GenerateAutoPostRequest) async throws -> GenerateAutoPostResponse {
        let body = try JSONEncoder().encode(payload)
        return try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/autopost/generate",
            bodyData: body
        )
    }

    func performAutoPostAction(autopostId: String, action: String) async throws -> AutoPostQueueActionResponse {
        let safeId = autopostId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? autopostId
        let payload = AutoPostQueueActionRequest(action: action)
        let body = try JSONEncoder().encode(payload)
        return try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/autopost/\(safeId)/action",
            bodyData: body
        )
    }

    // MARK: - 7D. 12-Tool Creator Marketing Arsenal (`Toolkit`)

    func fetchCreatorToolkit() async throws -> CreatorToolkitResponse {
        var response: CreatorToolkitResponse = try await send(
            method: "GET",
            path: "/api/v1/universal/partner-network/toolkit"
        )
        if !response.bioProfile.publicUrl.isEmpty {
            response.bioProfile.publicUrl = Self.sanitizePublicUrl(response.bioProfile.publicUrl)
        }
        return response
    }

    func saveBioProfile(_ payload: SaveBioProfileRequest) async throws -> SaveBioProfileResponse {
        let body = try JSONEncoder().encode(payload)
        var response: SaveBioProfileResponse = try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/toolkit/bio-profile",
            bodyData: body
        )
        if var profile = response.bioProfile, !profile.publicUrl.isEmpty {
            profile.publicUrl = Self.sanitizePublicUrl(profile.publicUrl)
            response.bioProfile = profile
        }
        return response
    }

    func createNamedPromoCode(code: String) async throws -> CreatePromoCodeResponse {
        let payload = CreatePromoCodeRequest(code: code.uppercased())
        let body = try JSONEncoder().encode(payload)
        return try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/toolkit/promo-code",
            bodyData: body
        )
    }

    func generateAiViralScript(_ payload: GenerateAiScriptRequest) async throws -> GenerateAiScriptResponse {
        let body = try JSONEncoder().encode(payload)
        return try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/toolkit/ai-script",
            bodyData: body
        )
    }

    // MARK: - 7E. 5-Layer Creator Training Academy & 24/7 AI Coach (`ur | ar | en | tl`)

    func fetchCreatorAcademy(language: String) async throws -> CreatorAcademyResponse {
        try await send(
            method: "GET",
            path: "/api/v1/universal/partner-network/academy",
            queryItems: [URLQueryItem(name: "lang", value: language.lowercased())]
        )
    }

    func saveAcademyProgress(_ payload: SaveAcademyProgressRequest) async throws -> SaveAcademyProgressResponse {
        let body = try JSONEncoder().encode(payload)
        return try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/academy/progress",
            bodyData: body
        )
    }

    func askAiMarketingCoach(_ payload: AskAiCoachRequest) async throws -> AskAiCoachResponse {
        let body = try JSONEncoder().encode(payload)
        return try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/academy/ai-coach",
            bodyData: body
        )
    }

    // MARK: - 7F. ⚡ 10-Second Quick Lead Sales (`GET & POST /quick-leads`)

    func fetchQuickLeads() async throws -> QuickLeadsResponse {
        try await send(
            method: "GET",
            path: "/api/v1/universal/partner-network/quick-leads"
        )
    }

    func submitQuickLead(_ payload: SubmitQuickLeadRequest) async throws -> SubmitQuickLeadResponse {
        let body = try JSONEncoder().encode(payload)
        return try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/quick-leads",
            bodyData: body
        )
    }

    // MARK: - 7G. 💬 ManyChat-Style Viral Comment-to-DM Engine (`/comment-dm/*`)

    func fetchCommentDm() async throws -> CommentDmDashboardResponse {
        try await send(
            method: "GET",
            path: "/api/v1/universal/partner-network/comment-dm"
        )
    }

    func createCommentDmRule(_ payload: CreateCommentDmRuleRequest) async throws -> CommentDmRuleMutationResponse {
        let body = try JSONEncoder().encode(payload)
        return try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/comment-dm/rules",
            bodyData: body
        )
    }

    func toggleCommentDmRule(ruleId: String) async throws -> CommentDmRuleMutationResponse {
        let safeId = ruleId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ruleId
        let emptyBody = try? JSONSerialization.data(withJSONObject: [String: String]())
        return try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/comment-dm/rules/\(safeId)/toggle",
            bodyData: emptyBody
        )
    }

    func deleteCommentDmRule(ruleId: String) async throws -> ActionMessageResponse {
        let safeId = ruleId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ruleId
        return try await send(
            method: "DELETE",
            path: "/api/v1/universal/partner-network/comment-dm/rules/\(safeId)"
        )
    }

    func simulateCommentDm(_ payload: SimulateCommentDmRequest) async throws -> SimulateCommentDmResponse {
        let body = try JSONEncoder().encode(payload)
        return try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/comment-dm/simulate",
            bodyData: body
        )
    }

    // MARK: - 7H. 📡 Multi-Live Restreaming & Live Shopping Studio (`/live-studio/*`)

    func fetchLiveStudio() async throws -> LiveStudioDashboardResponse {
        try await send(
            method: "GET",
            path: "/api/v1/universal/partner-network/live-studio"
        )
    }

    func saveLiveDestination(_ payload: SaveLiveDestinationRequest) async throws -> LiveDestinationMutationResponse {
        let body = try JSONEncoder().encode(payload)
        return try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/live-studio/destinations",
            bodyData: body
        )
    }

    func batchSaveLiveDestinations(_ items: [SaveLiveDestinationRequest]) async throws -> BatchLiveDestinationsMutationResponse {
        let batchPayload = BatchSaveLiveDestinationsRequest(destinations: items)
        let body = try JSONEncoder().encode(batchPayload)
        do {
            return try await send(
                method: "POST",
                path: "/api/v1/universal/partner-network/live-studio/destinations/batch-save",
                bodyData: body
            )
        } catch let apiError as PartnerApiError where apiError.statusCode == 404 || apiError.statusCode == 405 || apiError.statusCode == 501 {
            var saved: [LiveStreamDestination] = []
            var lastMessage = "Saved 4-channel simulcast RTMPS settings!"
            for item in items {
                let singleResp = try await saveLiveDestination(item)
                lastMessage = singleResp.message
                if let dest = singleResp.destination {
                    saved.append(dest)
                }
            }
            return BatchLiveDestinationsMutationResponse(ok: true, message: lastMessage, destinations: saved)
        }
    }

    // MARK: - 7I. Dedicated Affiliate Reels Feed & Guideline 1.2 UGC Safety (`/api/v1/reels/feed`)

    func fetchReelsFeed(page: Int = 1) async throws -> AffiliateReelsFeedResponse {
        let query = [
            URLQueryItem(name: "page", value: String(max(1, page))),
            URLQueryItem(name: "per_page", value: "20")
        ]
        return try await send(
            method: "GET",
            path: "/api/v1/reels/feed",
            queryItems: query
        )
    }

    func toggleReelLike(reelId: String) async throws {
        let safeId = reelId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? reelId
        let emptyBody = Data("{}".utf8)
        let _: ActionMessageResponse = try await send(
            method: "POST",
            path: "/api/reels/\(safeId)/like",
            bodyData: emptyBody
        )
    }

    func toggleReelSave(reelId: String) async throws -> ActionMessageResponse {
        let safeId = reelId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? reelId
        let emptyBody = Data("{}".utf8)
        return try await send(
            method: "POST",
            path: "/api/reels/\(safeId)/save",
            bodyData: emptyBody
        )
    }

    func toggleFollowCreator(userId: Int) async throws -> ActionMessageResponse {
        let emptyBody = Data("{}".utf8)
        return try await send(
            method: "POST",
            path: "/api/v1/users/\(userId)/follow",
            bodyData: emptyBody
        )
    }

    func reportAffiliateReel(
        reelId: String,
        creatorUserId: Int?,
        reason: String,
        blockCreator: Bool
    ) async throws {
        let safeId = reelId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? reelId
        var reportDict: [String: Any] = [
            "reel_id": reelId,
            "target_type": "reel",
            "target_id": reelId,
            "reason": reason,
            "block_user": blockCreator,
            "platform": "ios"
        ]
        if let creatorUserId, creatorUserId > 0 {
            reportDict["reported_user_id"] = creatorUserId
        }
        let body = try JSONSerialization.data(withJSONObject: reportDict)
        let reportPaths = [
            "/api/reels/\(safeId)/report",
            "/api/user/report"
        ]
        var reportError: Error?
        var reportSucceeded = false
        for path in reportPaths {
            do {
                let _: ActionMessageResponse = try await send(
                    method: "POST",
                    path: path,
                    bodyData: body
                )
                reportSucceeded = true
                break
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                reportError = error
            }
        }
        if !reportSucceeded {
            throw reportError ?? PartnerApiError(statusCode: 500, message: "Could not submit Reel report.")
        }

        if blockCreator, let creatorUserId, creatorUserId > 0 {
            let blockBody = try JSONSerialization.data(withJSONObject: [
                "blocked_user_id": creatorUserId,
                "user_id": creatorUserId
            ])
            let blockPaths = [
                "/api/reels/users/\(creatorUserId)/block",
                "/api/v1/chat/users/\(creatorUserId)/block"
            ]
            var blockError: Error?
            var blockSucceeded = false
            for path in blockPaths {
                do {
                    let _: ActionMessageResponse = try await send(
                        method: "POST",
                        path: path,
                        bodyData: blockBody
                    )
                    blockSucceeded = true
                    break
                } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                    throw apiError
                } catch {
                    blockError = error
                }
            }
            if !blockSucceeded {
                throw blockError ?? PartnerApiError(statusCode: 500, message: "Could not block creator.")
            }
        }
    }

    func reportUserOrContent(
        targetType: String,
        targetId: String,
        reportedUserId: Int? = nil,
        conversationId: String? = nil,
        messageId: String? = nil,
        reason: String,
        blockUser: Bool = false
    ) async throws -> ActionMessageResponse {
        var payload: [String: Any] = [
            "target_type": targetType,
            "target_id": targetId,
            "reason": reason,
            "block_user": blockUser,
            "platform": "ios"
        ]
        if let reportedUserId, reportedUserId > 0 {
            payload["reported_user_id"] = reportedUserId
            payload["user_id"] = reportedUserId
        }
        if let conversationId = PartnerURLNormalizer.cleanNonNullString(conversationId) {
            payload["conversation_id"] = conversationId
        }
        if let messageId = PartnerURLNormalizer.cleanNonNullString(messageId) {
            payload["message_id"] = messageId
        }
        let body = try JSONSerialization.data(withJSONObject: payload)
        return try await send(
            method: "POST",
            path: "/api/user/report",
            bodyData: body
        )
    }

    func blockUser(userId: Int) async throws -> ActionMessageResponse {
        let blockBody = try JSONSerialization.data(withJSONObject: [
            "blocked_user_id": userId,
            "user_id": userId
        ])
        let candidatePaths = [
            "/api/v1/chat/users/\(userId)/block",
            "/api/reels/users/\(userId)/block"
        ]
        var lastError: Error?
        for path in candidatePaths {
            do {
                return try await send(
                    method: "POST",
                    path: path,
                    bodyData: blockBody
                )
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                lastError = error
            }
        }
        throw lastError ?? PartnerApiError(statusCode: 500, message: "Could not block user right now.")
    }

    func clearArchiveConversation(conversation: MessengerConversation) async throws -> ActionMessageResponse {
        let emptyBody = Data("{}".utf8)
        let primaryUuid = conversation.uuid.isEmpty ? conversation.id : conversation.uuid
        let safeUuid = primaryUuid.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? primaryUuid
        var candidatePaths: [String] = []
        if let numId = PartnerURLNormalizer.extractNumericConversationId(
            explicitInt: conversation.numericId,
            stringCandidates: [conversation.id, conversation.uuid]
        ), numId > 0 {
            candidatePaths.append("/api/v1/chat/conversations/\(numId)/clear")
        }
        if !safeUuid.isEmpty {
            let uuidPath = "/api/v1/chat/conversations/\(safeUuid)/clear"
            if !candidatePaths.contains(uuidPath) {
                candidatePaths.append(uuidPath)
            }
        }
        var lastError: Error?
        for path in candidatePaths {
            do {
                return try await send(
                    method: "POST",
                    path: path,
                    bodyData: emptyBody
                )
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                lastError = error
            }
        }
        throw lastError ?? PartnerApiError(statusCode: 500, message: "Could not clear chat right now.")
    }

    func deleteLiveDestination(destinationId: String) async throws -> ActionMessageResponse {
        let safeId = destinationId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? destinationId
        return try await send(
            method: "DELETE",
            path: "/api/v1/universal/partner-network/live-studio/destinations/\(safeId)"
        )
    }

    func createLiveSession(_ payload: CreateLiveSessionRequest) async throws -> LiveSessionMutationResponse {
        let body = try JSONEncoder().encode(payload)
        return try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/live-studio/sessions",
            bodyData: body
        )
    }

    func performLiveSessionAction(
        sessionId: String,
        payload: LiveSessionActionRequest
    ) async throws -> LiveSessionMutationResponse {
        let safeId = sessionId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sessionId
        let body = try JSONEncoder().encode(payload)
        return try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/live-studio/sessions/\(safeId)/action",
            bodyData: body
        )
    }

    // MARK: - 7B. Creator Cloud SaaS Subscription & Usage Quotas

    func fetchSubscriptionStatus() async throws -> SubscriptionStatusResponse {
        return try await send(
            method: "GET",
            path: "/api/v1/universal/partner-network/subscription-status"
        )
    }

    // MARK: - 8. Universal Messenger & Calling Bridge (`LOCK-125` 1-Row-Per-Peer Deduplication)

    func fetchConversations(currentUserId: Int? = nil) async throws -> [MessengerConversation] {
        let candidatePaths = [
            "/api/v1/universal/partner-network/messenger/conversations",
            "/api/v1/chat/conversations",
            "/api/v1/messenger/threads"
        ]

        var lastError: Error?
        for path in candidatePaths {
            do {
                let envelope: MessengerConversationsEnvelope = try await send(method: "GET", path: path)
                return Self.deduplicateConversations(envelope.conversations, currentUserId: currentUserId)
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                lastError = error
            }
        }

        if let lastError {
            throw lastError
        }
        return []
    }

    func openDirectChat(
        peerUserId: Int?,
        offerId: String? = nil,
        identifier: String? = nil,
        initialMessage: String? = nil,
        openSupport: Bool = false,
        fallbackPeerName: String? = nil,
        fallbackPeerAvatar: String? = nil,
        currentUserId: Int? = nil
    ) async throws -> OpenedDirectChatResult {
        var primaryDict: [String: Any] = [:]
        if openSupport {
            primaryDict["target"] = "support"
            primaryDict["support"] = true
        }
        if let peerUserId, peerUserId > 0 {
            primaryDict["peer_user_id"] = peerUserId
            primaryDict["peer_id"] = peerUserId
            primaryDict["user_id"] = peerUserId
            primaryDict["recipient_id"] = peerUserId
        }
        if let offerId = PartnerURLNormalizer.cleanNonNullString(offerId) {
            primaryDict["offer_id"] = offerId
            primaryDict["offer_ref"] = offerId
        }
        if let identifier = PartnerURLNormalizer.cleanNonNullString(identifier) {
            if identifier.lowercased() == "support" || identifier.lowercased() == "support@lipslay.ae" {
                primaryDict["target"] = "support"
                primaryDict["support"] = true
            } else {
                primaryDict["identifier"] = identifier
                if identifier.contains("@") {
                    primaryDict["email"] = identifier
                } else if identifier.uppercased().hasPrefix("LIPS") || identifier.rangeOfCharacter(from: .letters) != nil {
                    primaryDict["affiliate_code"] = identifier.uppercased()
                    primaryDict["partner_code"] = identifier.uppercased()
                    primaryDict["code"] = identifier.uppercased()
                } else {
                    primaryDict["phone"] = identifier
                }
            }
        }
        if let initialMessage = PartnerURLNormalizer.cleanNonNullString(initialMessage) {
            primaryDict["initial_message"] = initialMessage
            primaryDict["message"] = initialMessage
        }

        let primaryBody = try JSONSerialization.data(withJSONObject: primaryDict)

        // 1. Primary Partner Network Canonical Bridge (`POST /messenger/open-direct` returns numeric `conversation_id`)
        if let direct: MessengerDirectOpenResponse = try? await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/messenger/open-direct",
            bodyData: primaryBody
        ) {
            let enriched = Self.enrichConversation(
                direct.conversation,
                explicitNumericId: direct.conversationId,
                fallbackPeerUserId: peerUserId,
                fallbackPeerName: fallbackPeerName,
                fallbackPeerAvatar: fallbackPeerAvatar
            )
            let normalizedInitial = Self.normalizeMessages(
                direct.initialMessages,
                conversationId: enriched.id,
                afterId: nil,
                currentUserId: currentUserId
            )
            return OpenedDirectChatResult(conversation: enriched, initialMessages: normalizedInitial)
        }

        // 2. Fallback by `peerUserId` to canonical `/api/messenger/open-user` or `/api/v1/chat/conversations`
        var resolvedConv: MessengerConversation?
        var resolvedNumericId: Int?
        if let peerUserId, peerUserId > 0 {
            let userBody = try JSONSerialization.data(withJSONObject: [
                "user_id": peerUserId,
                "recipient_id": peerUserId,
                "peer_id": peerUserId
            ])
            if let resp: MessengerDirectOpenResponse = try? await send(
                method: "POST",
                path: "/api/messenger/open-user",
                bodyData: userBody
            ) {
                resolvedConv = resp.conversation
                resolvedNumericId = resp.conversationId
            } else if let resp: MessengerDirectOpenResponse = try? await send(
                method: "POST",
                path: "/api/v1/chat/conversations",
                bodyData: userBody
            ) {
                resolvedConv = resp.conversation
                resolvedNumericId = resp.conversationId
            }
        }

        // 3. Fallback by `identifier` (phone / email / partner code) to `/api/v1/messenger/contacts/check-single`
        if resolvedConv == nil,
           let cleanIdentifier = PartnerURLNormalizer.cleanNonNullString(identifier) {
            let checkBody = try JSONSerialization.data(withJSONObject: [
                "identifier": cleanIdentifier,
                "phone": cleanIdentifier,
                "email": cleanIdentifier,
                "code": cleanIdentifier
            ])
            if let resp: MessengerDirectOpenResponse = try? await send(
                method: "POST",
                path: "/api/v1/messenger/contacts/check-single",
                bodyData: checkBody
            ) {
                resolvedConv = resp.conversation
                resolvedNumericId = resp.conversationId
            } else if let resp: MessengerDirectOpenResponse = try? await send(
                method: "POST",
                path: "/api/messenger/contacts/check-single",
                bodyData: checkBody
            ) {
                resolvedConv = resp.conversation
                resolvedNumericId = resp.conversationId
            }
        }

        guard let finalConv = resolvedConv else {
            throw PartnerApiError(
                statusCode: 404,
                message: "Could not locate a registered Lipslay Partner, Specialist, or Brand for that contact."
            )
        }

        let enriched = Self.enrichConversation(
            finalConv,
            explicitNumericId: resolvedNumericId,
            fallbackPeerUserId: peerUserId,
            fallbackPeerName: fallbackPeerName,
            fallbackPeerAvatar: fallbackPeerAvatar
        )

        var sentMessages: [MessengerMessage] = []
        if let initial = PartnerURLNormalizer.cleanNonNullString(initialMessage) {
            if let sent = try? await sendMessage(
                conversation: enriched,
                body: initial,
                replyToId: nil,
                replyPreview: nil,
                currentUserId: currentUserId
            ) {
                sentMessages = [sent]
            }
        }

        return OpenedDirectChatResult(conversation: enriched, initialMessages: sentMessages)
    }

    func fetchMessages(
        conversation: MessengerConversation,
        afterId: Int? = nil,
        currentUserId: Int? = nil
    ) async throws -> [MessengerMessage] {
        var query: [URLQueryItem] = []
        if let afterId, afterId > 0 {
            query.append(URLQueryItem(name: "after_id", value: String(afterId)))
        }

        let numId = PartnerURLNormalizer.extractNumericConversationId(
            explicitInt: conversation.numericId,
            stringCandidates: [conversation.id, conversation.uuid]
        )

        var candidatePaths: [String] = []
        // Strictly use verified positive integer `numId` for `{id}` routes — NEVER pass `"chat.conversation.X"`
        if let numId, numId > 0 {
            candidatePaths.append("/api/v1/universal/partner-network/messenger/conversations/\(numId)/messages")
            candidatePaths.append("/api/v1/chat/conversations/\(numId)/messages")
        }
        if !conversation.uuid.isEmpty {
            candidatePaths.append("/api/v1/messenger/conversations/\(conversation.uuid)/messages")
            candidatePaths.append("/api/messenger/conversations/\(conversation.uuid)/messages")
        }

        var lastError: Error?
        for path in candidatePaths {
            do {
                let envelope: MessengerMessagesEnvelope = try await send(
                    method: "GET",
                    path: path,
                    queryItems: query
                )
                return Self.normalizeMessages(
                    envelope.messages,
                    conversationId: conversation.id,
                    afterId: afterId,
                    currentUserId: currentUserId
                )
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                lastError = error
            }
        }

        if let lastError {
            throw lastError
        }
        return []
    }

    func sendMessage(
        conversation: MessengerConversation,
        body: String,
        replyToId: String? = nil,
        replyPreview: String? = nil,
        scheduledAtIso: String? = nil,
        currentUserId: Int? = nil
    ) async throws -> MessengerMessage {
        let formattedBody: String
        if let preview = PartnerURLNormalizer.cleanNonNullString(replyPreview) {
            formattedBody = "[Reply]: \(preview)\n\(body)"
        } else {
            formattedBody = body
        }

        var payload: [String: Any] = [
            "body": formattedBody,
            "message": formattedBody,
            "type": "text"
        ]
        if let replyToId = PartnerURLNormalizer.cleanNonNullString(replyToId) {
            payload["reply_to_id"] = replyToId
        }
        if let scheduledAtIso = PartnerURLNormalizer.cleanNonNullString(scheduledAtIso) {
            payload["scheduled_at"] = scheduledAtIso
        }
        let bodyData = try JSONSerialization.data(withJSONObject: payload)

        let candidatePaths = conversationMessageCandidatePaths(for: conversation)

        var lastError: Error?
        for path in candidatePaths {
            do {
                let envelope: MessengerSingleMessageEnvelope = try await send(
                    method: "POST",
                    path: path,
                    bodyData: bodyData
                )
                var msg = envelope.message
                msg.isMine = true
                if msg.deliveryState == .sending || msg.deliveryState == .failed {
                    msg.deliveryState = (msg.isRead || msg.readAt != nil) ? .delivered : .sent
                }
                if msg.body.isEmpty {
                    msg.body = body
                }
                if msg.replyPreview == nil {
                    msg.replyPreview = replyPreview
                }
                if msg.conversationId.isEmpty {
                    msg.conversationId = conversation.id
                }
                return msg
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                lastError = error
            }
        }

        throw lastError ?? PartnerApiError(statusCode: 500, message: "Message could not be delivered.")
    }

    private func conversationMessageCandidatePaths(for conversation: MessengerConversation) -> [String] {
        let numId = PartnerURLNormalizer.extractNumericConversationId(
            explicitInt: conversation.numericId,
            stringCandidates: [conversation.id, conversation.uuid]
        )
        var candidatePaths: [String] = []
        if let numId, numId > 0 {
            candidatePaths.append("/api/v1/universal/partner-network/messenger/conversations/\(numId)/messages")
            candidatePaths.append("/api/v1/chat/conversations/\(numId)/messages")
        }
        if !conversation.uuid.isEmpty {
            candidatePaths.append("/api/v1/messenger/conversations/\(conversation.uuid)/messages")
            candidatePaths.append("/api/messenger/conversations/\(conversation.uuid)/messages")
        }
        return candidatePaths
    }

    func sendPhotoMessage(
        conversation: MessengerConversation,
        jpegData: Data,
        caption: String = "📷 Photo"
    ) async throws -> MessengerMessage {
        let filename = "partner_chat_\(Int(Date().timeIntervalSince1970)).jpg"
        let numId = PartnerURLNormalizer.extractNumericConversationId(
            explicitInt: conversation.numericId,
            stringCandidates: [conversation.id, conversation.uuid]
        )

        var candidates: [(path: String, fieldName: String)] = []
        if let numId, numId > 0 {
            candidates.append(("/api/v1/universal/partner-network/messenger/conversations/\(numId)/messages", "file"))
            candidates.append(("/api/v1/chat/conversations/\(numId)/messages", "attachments[]"))
        }
        if !conversation.uuid.isEmpty {
            candidates.append(("/api/v1/messenger/conversations/\(conversation.uuid)/media", "file"))
            candidates.append(("/api/messenger/conversations/\(conversation.uuid)/media", "file"))
        }

        var lastError: Error?
        for item in candidates {
            do {
                let envelope: MessengerSingleMessageEnvelope = try await sendMultipart(
                    path: item.path,
                    fileData: jpegData,
                    filename: filename,
                    fieldName: item.fieldName,
                    mimeType: "image/jpeg",
                    extras: [
                        "type": "image",
                        "body": caption,
                        "message": caption
                    ]
                )
                var msg = envelope.message
                msg.isMine = true
                if msg.deliveryState == .sending || msg.deliveryState == .failed {
                    msg.deliveryState = (msg.isRead || msg.readAt != nil) ? .delivered : .sent
                }
                if msg.body.isEmpty { msg.body = caption }
                return msg
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                lastError = error
            }
        }

        throw lastError ?? PartnerApiError(statusCode: 500, message: "Photo upload failed.")
    }

    func sendVoiceMessage(
        conversation: MessengerConversation,
        m4aData: Data,
        durationSeconds: Int
    ) async throws -> MessengerMessage {
        let safeDuration = max(1, durationSeconds)
        let mins = safeDuration / 60
        let secs = safeDuration % 60
        let caption = String(format: "🎤 Voice Note (%d:%02d)", mins, secs)
        let filename = "partner_voice_\(Int(Date().timeIntervalSince1970)).m4a"
        let numId = PartnerURLNormalizer.extractNumericConversationId(
            explicitInt: conversation.numericId,
            stringCandidates: [conversation.id, conversation.uuid]
        )

        var candidates: [(path: String, fieldName: String)] = []
        if let numId, numId > 0 {
            candidates.append(("/api/v1/universal/partner-network/messenger/conversations/\(numId)/messages", "file"))
            candidates.append(("/api/v1/chat/conversations/\(numId)/messages", "attachments[]"))
        }
        if !conversation.uuid.isEmpty {
            candidates.append(("/api/v1/messenger/conversations/\(conversation.uuid)/media", "file"))
            candidates.append(("/api/messenger/conversations/\(conversation.uuid)/messages", "file"))
            candidates.append(("/api/messenger/conversations/\(conversation.uuid)/media", "file"))
        }

        var lastError: Error?
        for item in candidates {
            do {
                let envelope: MessengerSingleMessageEnvelope = try await sendMultipart(
                    path: item.path,
                    fileData: m4aData,
                    filename: filename,
                    fieldName: item.fieldName,
                    mimeType: "audio/m4a",
                    extras: [
                        "type": "audio",
                        "body": caption,
                        "message": caption,
                        "duration": "\(safeDuration)"
                    ]
                )
                var msg = envelope.message
                msg.isMine = true
                msg.messageType = "audio"
                if msg.audioDurationSeconds == nil {
                    msg.audioDurationSeconds = safeDuration
                }
                if msg.deliveryState == .sending || msg.deliveryState == .failed {
                    msg.deliveryState = (msg.isRead || msg.readAt != nil) ? .delivered : .sent
                }
                if msg.body.isEmpty { msg.body = caption }
                if msg.conversationId.isEmpty { msg.conversationId = conversation.id }
                return msg
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                lastError = error
            }
        }

        throw lastError ?? PartnerApiError(statusCode: 500, message: "Voice note upload failed.")
    }

    func markConversationRead(conversation: MessengerConversation) async {
        let emptyBody = Data("{}".utf8)
        let numId = PartnerURLNormalizer.extractNumericConversationId(
            explicitInt: conversation.numericId,
            stringCandidates: [conversation.id, conversation.uuid]
        )
        if let numId, numId > 0 {
            let _: ActionMessageResponse? = try? await send(
                method: "POST",
                path: "/api/v1/chat/conversations/\(numId)/read",
                bodyData: emptyBody
            )
        }
        if !conversation.uuid.isEmpty,
           let readBody = try? JSONSerialization.data(withJSONObject: [
               "conversation_uuid": conversation.uuid,
               "uuid": conversation.uuid
           ]) {
            let _: ActionMessageResponse? = try? await send(
                method: "POST",
                path: "/api/messenger/read",
                bodyData: readBody
            )
        }
    }

    // MARK: - 8B. Phase 4 Core-Chat Parity (Stories, Groups, Starred, Call Logs, Polls, Location, Docs, Reactions)

    func fetchMessengerStatusFeed() async throws -> PartnerStatusFeedEnvelope {
        let candidatePaths = [
            "/api/messenger/status-feed",
            "/api/stories"
        ]
        var lastError: Error?
        for path in candidatePaths {
            do {
                return try await send(method: "GET", path: path)
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                lastError = error
            }
        }
        throw lastError ?? PartnerApiError(statusCode: 500, message: "Could not load 24h stories feed.")
    }

    func createTextStatus(text: String, backgroundColorHex: String) async throws -> ActionMessageResponse {
        let payload: [String: Any] = [
            "type": "text",
            "media_type": "text",
            "body": text,
            "text": text,
            "caption": text,
            "background_color": backgroundColorHex,
            "bg_color": backgroundColorHex
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        let candidatePaths = [
            "/api/stories",
            "/api/messenger/status"
        ]
        var lastError: Error?
        for path in candidatePaths {
            do {
                return try await send(method: "POST", path: path, bodyData: body)
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                lastError = error
            }
        }
        throw lastError ?? PartnerApiError(statusCode: 500, message: "Could not publish 24h status.")
    }

    func createPhotoStatus(jpegData: Data, caption: String) async throws -> ActionMessageResponse {
        let filename = "partner_story_\(Int(Date().timeIntervalSince1970)).jpg"
        let candidates: [(path: String, field: String)] = [
            ("/api/stories", "media"),
            ("/api/stories", "file"),
            ("/api/messenger/status", "media"),
            ("/api/messenger/status", "image")
        ]
        var lastError: Error?
        for item in candidates {
            do {
                return try await sendMultipart(
                    path: item.path,
                    fileData: jpegData,
                    filename: filename,
                    fieldName: item.field,
                    mimeType: "image/jpeg",
                    extras: [
                        "type": "image",
                        "media_type": "image",
                        "caption": caption,
                        "text": caption,
                        "body": caption
                    ]
                )
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                lastError = error
            }
        }
        throw lastError ?? PartnerApiError(statusCode: 500, message: "Could not upload photo status.")
    }

    func markStorySeen(storyId: String) async {
        let safeId = storyId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? storyId
        let emptyBody = Data("{}".utf8)
        for path in ["/api/stories/\(safeId)/seen", "/api/messenger/status/\(safeId)/view"] {
            if let _: ActionMessageResponse = try? await send(method: "POST", path: path, bodyData: emptyBody) {
                return
            }
        }
    }

    func createGroupOrBroadcast(
        name: String,
        participantIds: [Int],
        isBroadcast: Bool,
        initialMessage: String? = nil
    ) async throws -> MessengerDirectOpenResponse {
        var payload: [String: Any] = [
            "name": name,
            "title": name,
            "type": isBroadcast ? "broadcast" : "group",
            "is_broadcast": isBroadcast,
            "is_group": !isBroadcast,
            "participant_ids": participantIds,
            "member_ids": participantIds,
            "members": participantIds,
            "user_ids": participantIds
        ]
        if let initial = PartnerURLNormalizer.cleanNonNullString(initialMessage) {
            payload["initial_message"] = initial
            payload["message"] = initial
        }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let candidatePaths = [
            "/api/messenger/groups",
            "/api/v1/chat/conversations"
        ]
        var lastError: Error?
        for path in candidatePaths {
            do {
                return try await send(method: "POST", path: path, bodyData: body)
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                lastError = error
            }
        }
        throw lastError ?? PartnerApiError(statusCode: 500, message: "Could not create \(isBroadcast ? "broadcast" : "group").")
    }

    func fetchStarredMessages() async throws -> [MessengerMessage] {
        let env: PartnerStarredMessagesEnvelope = try await send(method: "GET", path: "/api/messenger/starred")
        return env.messages
    }

    func fetchCallHistory() async throws -> [PartnerCallLogItem] {
        let candidatePaths = [
            "/api/messenger/call-history",
            "/api/v1/messenger/call-history"
        ]
        var lastError: Error?
        for path in candidatePaths {
            do {
                let env: PartnerCallHistoryEnvelope = try await send(method: "GET", path: path)
                return env.calls
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                lastError = error
            }
        }
        throw lastError ?? PartnerApiError(statusCode: 500, message: "Could not load call history.")
    }

    func sendPollMessage(
        conversation: MessengerConversation,
        question: String,
        options: [String],
        allowMultiple: Bool
    ) async throws -> MessengerMessage {
        let cleanQuestion = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOptions = options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let optionObjects: [[String: Any]] = cleanOptions.enumerated().map { idx, text in
            [
                "id": idx,
                "text": text,
                "votes": 0,
                "votes_count": 0
            ]
        }
        let pollBody = "📊 Poll: \(cleanQuestion)"
        let pollStruct: [String: Any] = [
            "question": cleanQuestion,
            "options": optionObjects,
            "allow_multiple": allowMultiple
        ]
        let payload: [String: Any] = [
            "type": "poll",
            "body": pollBody,
            "message": pollBody,
            "question": cleanQuestion,
            "options": cleanOptions,
            "allow_multiple": allowMultiple,
            "meta": pollStruct,
            "poll": pollStruct
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: payload)
        let candidatePaths = conversationMessageCandidatePaths(for: conversation)
        var lastError: Error?
        for path in candidatePaths {
            do {
                let envelope: MessengerSingleMessageEnvelope = try await send(
                    method: "POST",
                    path: path,
                    bodyData: bodyData
                )
                var msg = envelope.message
                msg.isMine = true
                msg.messageType = "poll"
                if msg.poll == nil {
                    msg.poll = PartnerMessengerPollData(
                        question: cleanQuestion,
                        options: cleanOptions.enumerated().map {
                            PartnerMessengerPollOption(id: "\($0.offset)", text: $0.element, votesCount: 0, isSelectedByMe: false)
                        },
                        allowMultiple: allowMultiple
                    )
                }
                if msg.conversationId.isEmpty { msg.conversationId = conversation.id }
                return msg
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                lastError = error
            }
        }
        throw lastError ?? PartnerApiError(statusCode: 500, message: "Could not send poll.")
    }

    func voteOnPoll(
        messageRef: String,
        optionId: String,
        optionIndex: Int,
        optionText: String
    ) async throws -> MessengerSingleMessageEnvelope? {
        let safeRef = messageRef.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? messageRef
        let payload: [String: Any] = [
            "option_id": Int(optionId) ?? optionId,
            "option_index": optionIndex,
            "option": optionText
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        let candidatePaths = [
            "/api/v1/messenger/polls/\(safeRef)/vote",
            "/api/messenger/polls/\(safeRef)/vote"
        ]
        var lastError: Error?
        for path in candidatePaths {
            do {
                let env: MessengerSingleMessageEnvelope = try await send(method: "POST", path: path, bodyData: body)
                return env
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                lastError = error
            }
        }
        if let lastError { throw lastError }
        return nil
    }

    func sendLocationMessage(
        conversation: MessengerConversation,
        location: PartnerMessageLocation
    ) async throws -> MessengerMessage {
        let label = location.address.isEmpty
            ? "📍 \(location.name)"
            : "📍 \(location.name) • \(location.address)"
        let locDict: [String: Any] = [
            "name": location.name,
            "location_name": location.name,
            "address": location.address,
            "latitude": location.latitude,
            "longitude": location.longitude
        ]
        let payload: [String: Any] = [
            "type": "location",
            "body": label,
            "message": label,
            "latitude": location.latitude,
            "longitude": location.longitude,
            "location_name": location.name,
            "address": location.address,
            "location": locDict,
            "meta": locDict
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: payload)
        let candidatePaths = conversationMessageCandidatePaths(for: conversation)
        var lastError: Error?
        for path in candidatePaths {
            do {
                let envelope: MessengerSingleMessageEnvelope = try await send(method: "POST", path: path, bodyData: bodyData)
                var msg = envelope.message
                msg.isMine = true
                msg.messageType = "location"
                if msg.location == nil { msg.location = location }
                if msg.body.isEmpty { msg.body = label }
                if msg.conversationId.isEmpty { msg.conversationId = conversation.id }
                return msg
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                lastError = error
            }
        }
        throw lastError ?? PartnerApiError(statusCode: 500, message: "Could not share location card.")
    }

    func sendDocumentMessage(
        conversation: MessengerConversation,
        fileData: Data,
        filename: String,
        mimeType: String,
        caption: String
    ) async throws -> MessengerMessage {
        // 1. Try canonical /api/v1/messenger/media/upload, /api/messenger/media/upload, or /api/upload first
        var uploadedUrl: String?
        for uploadPath in ["/api/v1/messenger/media/upload", "/api/messenger/media/upload", "/api/upload"] {
            do {
                let uploaded: PartnerUploadedFileResponse = try await sendMultipart(
                    path: uploadPath,
                    fileData: fileData,
                    filename: filename,
                    fieldName: "file",
                    mimeType: mimeType,
                    extras: ["type": "document", "filename": filename]
                )
                if !uploaded.url.isEmpty {
                    uploadedUrl = uploaded.url
                    break
                }
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                continue
            }
        }

        let candidatePaths = conversationMessageCandidatePaths(for: conversation)
        if let uploadedUrl {
            let payload: [String: Any] = [
                "type": "document",
                "body": caption,
                "message": caption,
                "media_url": uploadedUrl,
                "file_url": uploadedUrl,
                "attachment_url": uploadedUrl,
                "file_name": filename,
                "mime_type": mimeType,
                "meta": [
                    "file_name": filename,
                    "mime_type": mimeType,
                    "url": uploadedUrl
                ]
            ]
            let bodyData = try JSONSerialization.data(withJSONObject: payload)
            for path in candidatePaths {
                if let env: MessengerSingleMessageEnvelope = try? await send(method: "POST", path: path, bodyData: bodyData) {
                    var msg = env.message
                    msg.isMine = true
                    msg.messageType = "document"
                    if msg.mediaUrl == nil { msg.mediaUrl = uploadedUrl }
                    if msg.attachmentFileName == nil { msg.attachmentFileName = filename }
                    if msg.attachmentMimeType == nil { msg.attachmentMimeType = mimeType }
                    if msg.conversationId.isEmpty { msg.conversationId = conversation.id }
                    return msg
                }
            }
        }

        // 2. Fallback: direct multipart upload to conversation message paths
        var lastError: Error?
        for path in candidatePaths {
            do {
                let env: MessengerSingleMessageEnvelope = try await sendMultipart(
                    path: path,
                    fileData: fileData,
                    filename: filename,
                    fieldName: "file",
                    mimeType: mimeType,
                    extras: [
                        "type": "document",
                        "body": caption,
                        "message": caption,
                        "file_name": filename
                    ]
                )
                var msg = env.message
                msg.isMine = true
                msg.messageType = "document"
                if msg.attachmentFileName == nil { msg.attachmentFileName = filename }
                if msg.attachmentMimeType == nil { msg.attachmentMimeType = mimeType }
                if msg.conversationId.isEmpty { msg.conversationId = conversation.id }
                return msg
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                lastError = error
            }
        }
        throw lastError ?? PartnerApiError(statusCode: 500, message: "Document upload failed.")
    }

    func reactToMessage(messageRef: String, emoji: String) async throws -> ActionMessageResponse {
        let safeRef = messageRef.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? messageRef
        let body = try JSONSerialization.data(withJSONObject: ["emoji": emoji, "reaction": emoji])
        let paths = [
            "/api/v1/messenger/messages/\(safeRef)/react",
            "/api/messenger/messages/\(safeRef)/react"
        ]
        var lastError: Error?
        for path in paths {
            do {
                return try await send(method: "POST", path: path, bodyData: body)
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                lastError = error
            }
        }
        throw lastError ?? PartnerApiError(statusCode: 500, message: "Could not send reaction.")
    }

    func toggleStarMessage(messageRef: String) async throws -> ActionMessageResponse {
        let safeRef = messageRef.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? messageRef
        let emptyBody = Data("{}".utf8)
        let paths = [
            "/api/v1/messenger/messages/\(safeRef)/star",
            "/api/messenger/messages/\(safeRef)/star"
        ]
        var lastError: Error?
        for path in paths {
            do {
                return try await send(method: "POST", path: path, bodyData: emptyBody)
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                lastError = error
            }
        }
        throw lastError ?? PartnerApiError(statusCode: 500, message: "Could not update starred state.")
    }

    func editMessage(messageRef: String, newBody: String) async throws -> MessengerSingleMessageEnvelope {
        let safeRef = messageRef.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? messageRef
        let body = try JSONSerialization.data(withJSONObject: [
            "body": newBody,
            "message": newBody,
            "text": newBody
        ])
        let paths = [
            "/api/v1/messenger/messages/\(safeRef)",
            "/api/messenger/messages/\(safeRef)"
        ]
        var lastError: Error?
        for path in paths {
            do {
                return try await send(method: "PUT", path: path, bodyData: body)
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                lastError = error
            }
        }
        throw lastError ?? PartnerApiError(statusCode: 500, message: "Could not edit message.")
    }

    func deleteMessage(messageRef: String) async throws -> ActionMessageResponse {
        let safeRef = messageRef.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? messageRef
        let paths = [
            "/api/v1/messenger/messages/\(safeRef)",
            "/api/messenger/messages/\(safeRef)"
        ]
        var lastError: Error?
        for path in paths {
            do {
                return try await send(method: "DELETE", path: path)
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                lastError = error
            }
        }
        throw lastError ?? PartnerApiError(statusCode: 500, message: "Could not delete message.")
    }

    // MARK: - 8C. Reels Comments, Native Reel Publish, Complimentary Appreciation & Read-Only VIP Power Pass

    func fetchReelComments(reelId: String) async throws -> [PartnerReelCommentItem] {
        let safeId = reelId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? reelId
        let res: PartnerReelCommentsResponse = try await send(method: "GET", path: "/api/reels/\(safeId)/comments")
        return res.comments
    }

    func postReelComment(reelId: String, body: String) async throws -> PartnerReelCommentItem? {
        let safeId = reelId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? reelId
        let payload = try JSONSerialization.data(withJSONObject: [
            "body": body,
            "comment": body,
            "text": body
        ])
        let res: PartnerReelCommentsResponse = try await send(method: "POST", path: "/api/reels/\(safeId)/comments", bodyData: payload)
        return res.postedComment ?? res.comments.first
    }

    func reportReelComment(
        reelId: String,
        commentId: String,
        reportedUserId: Int? = nil,
        reason: String
    ) async throws -> ActionMessageResponse {
        var payloadDict: [String: Any] = [
            "reel_id": reelId,
            "comment_id": commentId,
            "target_type": "reel_comment",
            "target_id": commentId,
            "reason": reason,
            "notes": "Reel #\(reelId) comment #\(commentId): \(reason)",
            "category": "other",
            "evidence": [
                "reel_id": reelId,
                "comment_id": commentId
            ],
            "platform": "ios"
        ]
        var paths = [
            "/api/v1/messenger/report-abuse",
            "/api/messenger/report-abuse"
        ]
        if let reportedUserId, reportedUserId > 0 {
            payloadDict["reported_user_id"] = reportedUserId
            paths.append("/api/user/report")
        }
        let payload = try JSONSerialization.data(withJSONObject: payloadDict)
        var lastError: Error?
        for path in paths {
            do {
                return try await send(method: "POST", path: path, bodyData: payload)
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                lastError = error
            }
        }
        throw lastError ?? PartnerApiError(statusCode: 500, message: "Could not report comment.")
    }

    func publishCreatorReel(
        fileData: Data,
        filename: String,
        mimeType: String,
        caption: String,
        promoCode: String,
        offerRef: String?,
        serviceTitle: String?
    ) async throws -> ActionMessageResponse {
        var extras: [String: String] = [
            "caption": caption,
            "title": caption,
            "promo_code": promoCode,
            "platform": "ios"
        ]
        if let offerRef = PartnerURLNormalizer.cleanNonNullString(offerRef) {
            extras["offer_ref"] = offerRef
            extras["offer_id"] = offerRef
        }
        if let serviceTitle = PartnerURLNormalizer.cleanNonNullString(serviceTitle) {
            extras["service_title"] = serviceTitle
        }

        let candidates: [(path: String, field: String)] = [
            ("/api/reels", mimeType.hasPrefix("video/") ? "video" : "media"),
            ("/api/reels", "file"),
            ("/api/discover/reels", mimeType.hasPrefix("video/") ? "video" : "media"),
            ("/api/discover/reels", "file")
        ]
        var lastError: Error?
        for item in candidates {
            do {
                return try await sendMultipart(
                    path: item.path,
                    fileData: fileData,
                    filename: filename,
                    fieldName: item.field,
                    mimeType: mimeType,
                    extras: extras
                )
            } catch let apiError as PartnerApiError where apiError.isUnauthorized {
                throw apiError
            } catch {
                lastError = error
            }
        }
        throw lastError ?? PartnerApiError(statusCode: 500, message: "Could not publish Reel.")
    }

    func sendComplimentaryReelAppreciation(
        reelId: String,
        emoji: String,
        label: String
    ) async throws -> ActionMessageResponse {
        let safeId = reelId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? reelId
        let payload = try JSONSerialization.data(withJSONObject: [
            "emoji": emoji,
            "gift_type": label,
            "reaction": label,
            "amount": 0,
            "coins": 0,
            "is_complimentary": true
        ])
        return try await send(
            method: "POST",
            path: "/api/reels/\(safeId)/gift",
            bodyData: payload
        )
    }

    func fetchVipLoyaltyStatus() async throws -> PartnerVipLoyaltyStatus {
        try await send(
            method: "GET",
            path: "/api/messenger/vip-loyalty-status"
        )
    }

    // MARK: - Sanctum Authentication (`/api/v1/universal/partner-network/auth/*`)

    func login(identifier: String, password: String, phoneE164: String? = nil) async throws -> AuthSession {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        var payload: [String: Any] = [
            "identifier": trimmed,
            "email": trimmed,
            "username": trimmed,
            "password": password,
            "app_context": "partner_hub",
            "registration_source": "partner_hub",
            "platform": "ios",
            "customer_source": "partner_hub",
            "bundle_id": "com.lipslay.partnerhub",
            "device_name": "Lipslay Partner Hub iOS"
        ]
        if let phone = PartnerURLNormalizer.cleanNonNullString(phoneE164) {
            payload["number"] = phone
            payload["number_e164"] = phone
            payload["phone"] = phone
        }
        let body = try JSONSerialization.data(withJSONObject: payload)

        let candidatePaths = [
            "/api/v1/universal/partner-network/auth/login",
            "/api/customerLogin"
        ]

        var resolvedAuth: AuthSession?
        var lastError: Error?
        for path in candidatePaths {
            do {
                let auth: AuthSession = try await send(
                    method: "POST",
                    path: path,
                    bodyData: body,
                    isAuthEndpoint: true
                )
                resolvedAuth = auth
                break
            } catch let apiErr as PartnerApiError where apiErr.statusCode == 404 {
                lastError = apiErr
                continue
            } catch {
                throw error
            }
        }

        guard let customerAuth = resolvedAuth, !customerAuth.token.isEmpty else {
            if let lastError { throw lastError }
            throw PartnerApiError(statusCode: 401, message: "Invalid credentials. Please check your email/phone and password.")
        }
        persistAuth(customerAuth)
        return customerAuth
    }

    func register(name: String, email: String, phone: String, password: String) async throws -> AuthSession {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPhone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload: [String: Any] = [
            "name": cleanName,
            "email": cleanEmail,
            "number": cleanPhone,
            "phone": cleanPhone,
            "whatsapp": cleanPhone,
            "password": password,
            "password_confirmation": password,
            "app_context": "partner_hub",
            "registration_source": "partner_hub",
            "platform": "ios",
            "customer_source": "partner_hub",
            "bundle_id": "com.lipslay.partnerhub",
            "device_name": "Lipslay Partner Hub iOS"
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)

        let candidatePaths = [
            "/api/v1/universal/partner-network/auth/register",
            "/api/v1/auth/register"
        ]

        var resolvedAuth: AuthSession?
        var lastError: Error?
        for path in candidatePaths {
            do {
                let auth: AuthSession = try await send(
                    method: "POST",
                    path: path,
                    bodyData: body,
                    isAuthEndpoint: true
                )
                resolvedAuth = auth
                break
            } catch let apiErr as PartnerApiError where apiErr.statusCode == 404 {
                lastError = apiErr
                continue
            } catch {
                throw error
            }
        }

        guard let auth = resolvedAuth, !auth.token.isEmpty else {
            if let lastError { throw lastError }
            throw PartnerApiError(statusCode: 422, message: "Could not complete account registration. Please check your details.")
        }
        persistAuth(auth)
        return auth
    }

    func signInWithApple(
        identityToken: String,
        authorizationCode: String,
        fullName: String?,
        email: String?,
        appleUserIdentifier: String
    ) async throws -> AuthSession {
        var payload: [String: Any] = [
            "identity_token": identityToken,
            "authorization_code": authorizationCode,
            "apple_user_id": appleUserIdentifier,
            "app_context": "partner_hub",
            "registration_source": "partner_hub",
            "platform": "ios",
            "customer_source": "partner_hub",
            "bundle_id": "com.lipslay.partnerhub",
            "device_name": "Lipslay Partner Hub iOS"
        ]
        if let cleanName = PartnerURLNormalizer.cleanNonNullString(fullName) {
            payload["name"] = cleanName
            payload["full_name"] = cleanName
        }
        if let cleanEmail = PartnerURLNormalizer.cleanNonNullString(email) {
            payload["email"] = cleanEmail
        }
        let body = try JSONSerialization.data(withJSONObject: payload)

        let auth: AuthSession = try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/auth/apple",
            bodyData: body,
            isAuthEndpoint: true
        )
        guard !auth.token.isEmpty else {
            throw PartnerApiError(statusCode: 401, message: "Apple Sign-In did not return a session token.")
        }
        persistAuth(auth)
        return auth
    }

    func completeOAuthSession(
        token: String,
        fallbackQueryItems: [URLQueryItem] = []
    ) async throws -> AuthSession {
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty else {
            throw PartnerApiError(statusCode: 401, message: "Sign-in did not return a valid session token.")
        }

        keychain.saveToken(cleanToken)

        let queryVal: ([String]) -> String? = { keys in
            for key in keys {
                if let raw = fallbackQueryItems.first(where: { $0.name.lowercased() == key.lowercased() })?.value,
                   let clean = PartnerURLNormalizer.cleanNonNullString(raw) {
                    return clean
                }
            }
            return nil
        }

        if let fetched: AuthSession = try? await send(
            method: "GET",
            path: "/api/user",
            isAuthEndpoint: true
        ) {
            let finalSession = AuthSession(
                token: fetched.token.isEmpty ? cleanToken : fetched.token,
                user: fetched.user
            )
            persistAuth(finalSession)
            return finalSession
        }

        let userId = Int(queryVal(["user_id", "id"]) ?? "") ?? 0
        let userName = queryVal(["name", "full_name", "display_name"]) ?? "Lipslay Partner"
        let userEmail = queryVal(["email"]) ?? ""
        let userPhone = queryVal(["phone", "number"]) ?? ""
        let partnerCode = queryVal(["partner_code", "referral_code", "promo_code"]) ?? ""
        let userRole = queryVal(["role", "user_type"]) ?? "affiliate"
        let avatarUrl = queryVal(["avatar_url", "avatar"])

        let fallbackProfile = PartnerUserProfile(
            id: userId,
            name: userName,
            email: userEmail,
            phone: userPhone,
            role: userRole,
            partnerCode: partnerCode,
            avatarUrl: avatarUrl
        )
        let session = AuthSession(token: cleanToken, user: fallbackProfile)
        persistAuth(session)
        return session
    }

    func sendAuthOtp(
        identifier: String,
        channel: String,
        purpose: String = "login",
        name: String? = nil
    ) async throws -> AuthOtpSendResponse {
        let cleanId = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let isEmail = channel.lowercased() == "email" || cleanId.contains("@")
        var payload: [String: Any] = [
            "identifier": cleanId,
            "channel": isEmail ? "email" : "phone",
            "purpose": purpose,
            "app_context": "partner_hub",
            "registration_source": "partner_hub",
            "platform": "ios",
            "customer_source": "partner_hub",
            "bundle_id": "com.lipslay.partnerhub",
            "device_name": "Lipslay Partner Hub iOS"
        ]
        if isEmail {
            payload["email"] = cleanId
        } else {
            payload["phone"] = cleanId
            payload["number"] = cleanId
        }
        if let cleanName = PartnerURLNormalizer.cleanNonNullString(name) {
            payload["name"] = cleanName
        }
        let body = try JSONSerialization.data(withJSONObject: payload)

        return try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/auth/otp/send",
            bodyData: body,
            isAuthEndpoint: true
        )
    }

    func verifyAuthOtp(
        identifier: String,
        channel: String,
        otpCode: String,
        name: String? = nil
    ) async throws -> AuthSession {
        let cleanId = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOtp = otpCode.trimmingCharacters(in: .whitespacesAndNewlines)
        let isEmail = channel.lowercased() == "email" || cleanId.contains("@")
        var payload: [String: Any] = [
            "identifier": cleanId,
            "channel": isEmail ? "email" : "phone",
            "otp": cleanOtp,
            "code": cleanOtp,
            "app_context": "partner_hub",
            "registration_source": "partner_hub",
            "platform": "ios",
            "customer_source": "partner_hub",
            "bundle_id": "com.lipslay.partnerhub",
            "device_name": "Lipslay Partner Hub iOS"
        ]
        if isEmail {
            payload["email"] = cleanId
        } else {
            payload["phone"] = cleanId
            payload["number"] = cleanId
        }
        if let cleanName = PartnerURLNormalizer.cleanNonNullString(name) {
            payload["name"] = cleanName
        }
        let body = try JSONSerialization.data(withJSONObject: payload)

        let auth: AuthSession = try await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/auth/otp/verify",
            bodyData: body,
            isAuthEndpoint: true
        )
        guard !auth.token.isEmpty else {
            throw PartnerApiError(statusCode: 422, message: "Invalid or expired verification code. Please request a fresh code.")
        }
        persistAuth(auth)
        return auth
    }

    func requestPasswordReset(identifier: String, phoneE164: String? = nil) async throws -> PasswordResetMutationResponse {
        let cleanId = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let isEmail = cleanId.contains("@")
        var payload: [String: Any] = [
            "identifier": cleanId,
            "channel": isEmail ? "email" : "phone",
            "purpose": "password_reset",
            "app_context": "partner_hub",
            "registration_source": "partner_hub",
            "platform": "ios",
            "customer_source": "partner_hub",
            "bundle_id": "com.lipslay.partnerhub",
            "device_name": "Lipslay Partner Hub iOS"
        ]
        if isEmail {
            payload["email"] = cleanId
        } else {
            let resolvedPhone = PartnerURLNormalizer.cleanNonNullString(phoneE164) ?? cleanId
            payload["phone"] = resolvedPhone
            payload["number"] = resolvedPhone
        }
        let body = try JSONSerialization.data(withJSONObject: payload)

        let candidatePaths = [
            "/api/v1/universal/partner-network/auth/password/forgot",
            "/api/v1/universal/partner-network/auth/otp/send"
        ]

        var lastError: Error?
        for path in candidatePaths {
            do {
                let resp: PasswordResetMutationResponse = try await send(
                    method: "POST",
                    path: path,
                    bodyData: body,
                    isAuthEndpoint: true
                )
                return resp
            } catch let apiErr as PartnerApiError where apiErr.statusCode == 404 {
                lastError = apiErr
                continue
            } catch {
                throw error
            }
        }
        throw lastError ?? PartnerApiError(statusCode: 422, message: "Unable to send password reset code right now.")
    }

    func confirmPasswordReset(
        identifier: String,
        code: String,
        newPassword: String,
        phoneE164: String? = nil
    ) async throws -> PasswordResetMutationResponse {
        let cleanId = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let isEmail = cleanId.contains("@")
        var payload: [String: Any] = [
            "identifier": cleanId,
            "channel": isEmail ? "email" : "phone",
            "token": cleanCode,
            "code": cleanCode,
            "otp": cleanCode,
            "password": newPassword,
            "password_confirmation": newPassword,
            "app_context": "partner_hub",
            "registration_source": "partner_hub",
            "platform": "ios",
            "customer_source": "partner_hub",
            "bundle_id": "com.lipslay.partnerhub",
            "device_name": "Lipslay Partner Hub iOS"
        ]
        if isEmail {
            payload["email"] = cleanId
        } else {
            let resolvedPhone = PartnerURLNormalizer.cleanNonNullString(phoneE164) ?? cleanId
            payload["phone"] = resolvedPhone
            payload["number"] = resolvedPhone
        }
        let body = try JSONSerialization.data(withJSONObject: payload)

        let candidatePaths = [
            "/api/v1/universal/partner-network/auth/password/reset"
        ]

        var lastError: Error?
        for path in candidatePaths {
            do {
                let resp: PasswordResetMutationResponse = try await send(
                    method: "POST",
                    path: path,
                    bodyData: body,
                    isAuthEndpoint: true
                )
                return resp
            } catch let apiErr as PartnerApiError where apiErr.statusCode == 404 {
                lastError = apiErr
                continue
            } catch {
                throw error
            }
        }
        throw lastError ?? PartnerApiError(statusCode: 422, message: "Unable to reset password. Please check your verification code.")
    }

    func registerPushDeviceToken(_ token: String, deviceType: String = "Partner Hub") async {
        let cleanToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanToken.isEmpty,
              let bearer = keychain.readToken(), !bearer.isEmpty else {
            return
        }
        let payload: [String: Any] = [
            "device_token": cleanToken,
            "apns_token": cleanToken,
            "fcm_token": cleanToken,
            "platform": "ios",
            "app_type": "Partner Hub",
            "device_type": deviceType
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return }
        let _: ActionMessageResponse? = try? await send(
            method: "POST",
            path: "/api/device-token",
            bodyData: body,
            isAuthEndpoint: true
        )
    }

    func unbindPushDeviceToken(apnsToken: String?, voipToken: String?) async {
        guard let bearer = keychain.readToken(), !bearer.isEmpty else {
            return
        }

        let cleanApns = (apnsToken ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var primaryPayload: [String: Any] = [
            "platform": "ios",
            "app_type": "Partner Hub",
            "device_type": "Partner Hub"
        ]
        if !cleanApns.isEmpty {
            primaryPayload["device_token"] = cleanApns
            primaryPayload["token"] = cleanApns
            primaryPayload["push_token"] = cleanApns
        }
        if let body = try? JSONSerialization.data(withJSONObject: primaryPayload) {
            if (try? await send(
                method: "POST",
                path: "/api/v1/notifications/unbind-token",
                bodyData: body,
                isAuthEndpoint: true
            ) as ActionMessageResponse) == nil {
                let _: ActionMessageResponse? = try? await send(
                    method: "POST",
                    path: "/api/notifications/unbind-token",
                    bodyData: body,
                    isAuthEndpoint: true
                )
            }
        }

        let cleanVoip = (voipToken ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanVoip.isEmpty && cleanVoip != cleanApns {
            let voipPayload: [String: Any] = [
                "device_token": cleanVoip,
                "token": cleanVoip,
                "voip_token": cleanVoip,
                "platform": "ios",
                "app_type": "Partner Hub VoIP",
                "device_type": "Partner Hub VoIP"
            ]
            if let voipBody = try? JSONSerialization.data(withJSONObject: voipPayload) {
                let _: ActionMessageResponse? = try? await send(
                    method: "POST",
                    path: "/api/v1/notifications/unbind-token",
                    bodyData: voipBody,
                    isAuthEndpoint: true
                )
            }
        }
    }

    func logout() async {
        let emptyBody = try? JSONSerialization.data(withJSONObject: [String: String]())
        let _: ActionMessageResponse? = try? await send(
            method: "POST",
            path: "/api/v1/universal/partner-network/auth/logout",
            bodyData: emptyBody,
            isAuthEndpoint: true
        )
        keychain.clearAll()
    }

    // MARK: - Deduplication & Normalization Helpers (`LOCK-125`)

    private static func deduplicateConversations(
        _ items: [MessengerConversation],
        currentUserId: Int?
    ) -> [MessengerConversation] {
        var seenIds = Set<String>()
        var seenPeerKeys = Set<String>()
        var output: [MessengerConversation] = []

        for conv in items {
            if let myId = currentUserId, myId > 0, conv.peerUserId == myId {
                continue
            }
            let lowerName = conv.peerName.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if blockedSyntheticPeerNames.contains(where: { lowerName.contains($0) }) {
                continue
            }
            if seenIds.contains(conv.id) {
                continue
            }
            seenIds.insert(conv.id)

            var keys: [String] = []
            if conv.isSupport {
                keys.append("support:lipslay_official")
            }
            if let pid = conv.peerUserId, pid > 0 {
                keys.append("uid:\(pid)")
            }
            let digits = conv.peerPhone.filter(\.isNumber)
            if digits.count >= 9 {
                keys.append("ph:\(digits.suffix(9))")
            }
            if keys.isEmpty && !lowerName.isEmpty {
                keys.append("name:\(lowerName)")
            }

            if keys.contains(where: { seenPeerKeys.contains($0) }) {
                continue
            }
            for k in keys {
                seenPeerKeys.insert(k)
            }
            output.append(conv)
        }
        return output
    }

    private static func enrichConversation(
        _ conv: MessengerConversation,
        explicitNumericId: Int?,
        fallbackPeerUserId: Int?,
        fallbackPeerName: String?,
        fallbackPeerAvatar: String?
    ) -> MessengerConversation {
        var copy = conv
        if let resolvedNum = PartnerURLNormalizer.extractNumericConversationId(
            explicitInt: explicitNumericId ?? copy.numericId,
            stringCandidates: [copy.id, copy.uuid]
        ) {
            copy.numericId = resolvedNum
            copy.id = String(resolvedNum)
            if copy.uuid.isEmpty || copy.uuid == String(resolvedNum) {
                copy.uuid = "chat.conversation.\(resolvedNum)"
            }
        }
        if copy.peerUserId == nil {
            copy.peerUserId = fallbackPeerUserId
        }
        if let fallbackPeerName = PartnerURLNormalizer.cleanNonNullString(fallbackPeerName),
           copy.peerName.isEmpty || copy.peerName == "Lipslay Specialist" {
            copy.peerName = fallbackPeerName
        }
        if copy.peerAvatar == nil {
            copy.peerAvatar = PartnerURLNormalizer.normalizeAssetURL(fallbackPeerAvatar)
        }
        return copy
    }

    private static func normalizeMessages(
        _ raw: [MessengerMessage],
        conversationId: String,
        afterId: Int?,
        currentUserId: Int?
    ) -> [MessengerMessage] {
        var list = raw.map { item -> MessengerMessage in
            var copy = item
            if copy.conversationId.isEmpty {
                copy.conversationId = conversationId
            }
            if let myId = currentUserId, myId > 0, let senderId = copy.senderId, senderId > 0 {
                copy.isMine = (senderId == myId)
            }
            if let rawMedia = copy.mediaUrl, !rawMedia.isEmpty {
                let cleanMedia = Self.sanitizePublicUrl(rawMedia)
                copy.mediaUrl = cleanMedia.isEmpty ? nil : cleanMedia
            }
            return copy
        }

        if let afterId, afterId > 0 {
            list = list.filter { msg in
                if let num = msg.numericId {
                    return num > afterId
                }
                return true
            }
        }

        list.sort { lhs, rhs in
            if let lNum = lhs.numericId, let rNum = rhs.numericId, lNum != rNum {
                return lNum < rNum
            }
            return false
        }
        return list
    }

    // MARK: - Internal Request Pipeline

    private func persistAuth(_ session: AuthSession) {
        keychain.saveToken(session.token)
        keychain.saveProfile(session.user)
    }

    private func buildURL(path: String, queryItems: [URLQueryItem] = []) throws -> URL {
        let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
        let rawBase: String
        if baseURLString.lowercased().hasSuffix("/api") && normalizedPath.lowercased().hasPrefix("/api/") {
            rawBase = String(baseURLString.dropLast(4))
        } else {
            rawBase = baseURLString
        }

        guard var components = URLComponents(string: rawBase + normalizedPath) else {
            throw PartnerApiError(statusCode: 0, message: "Invalid API URL configuration.")
        }

        if components.scheme?.lowercased() == "http" {
            #if DEBUG
            if let host = components.host?.lowercased(), Self.isLocalOrDevHost(host) {
                // Allow http://partner.lipslaycom.test, localhost, 127.0.0.1, 192.168.*, and 10.* in DEBUG builds
            } else {
                components.scheme = "https"
            }
            #else
            components.scheme = "https"
            #endif
        }

        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }

        guard let url = components.url else {
            throw PartnerApiError(statusCode: 0, message: "Could not construct endpoint URL.")
        }
        return url
    }

    /// Rewrites any leaked local/dev origins embedded inside raw JSON strings before decoding in Release builds; preserves local dev hosts in `#if DEBUG`.
    private static func sanitizeResponseData(_ data: Data) -> Data {
        #if DEBUG
        return data
        #else
        guard !data.isEmpty,
              let text = String(data: data, encoding: .utf8),
              text.contains(".test") || text.contains("localhost") || text.contains("127.0.0.1") || text.contains("192.168.") || text.contains("10.") else {
            return data
        }

        var cleaned = text
            .replacingOccurrences(of: "http:\\/\\/partner.lipslaycom.test", with: "https:\\/\\/lipslay.ae")
            .replacingOccurrences(of: "https:\\/\\/partner.lipslaycom.test", with: "https:\\/\\/lipslay.ae")
            .replacingOccurrences(of: "http://partner.lipslaycom.test", with: "https://lipslay.ae")
            .replacingOccurrences(of: "https://partner.lipslaycom.test", with: "https://lipslay.ae")
            .replacingOccurrences(of: "http:\\/\\/lipslaycom.test", with: "https:\\/\\/lipslay.ae")
            .replacingOccurrences(of: "http://lipslaycom.test", with: "https://lipslay.ae")
            .replacingOccurrences(of: "http:\\/\\/localhost", with: "https:\\/\\/lipslay.ae")
            .replacingOccurrences(of: "http://localhost", with: "https://lipslay.ae")
            .replacingOccurrences(of: "http:\\/\\/127.0.0.1", with: "https:\\/\\/lipslay.ae")
            .replacingOccurrences(of: "http://127.0.0.1", with: "https://lipslay.ae")

        if let regex = try? NSRegularExpression(pattern: #"https?:(\\/\\/|//)(localhost|127\.0\.0\.1|192\.168\.\d+\.\d+|10\.\d+\.\d+\.\d+)(:\d+)?"#, options: [.caseInsensitive]) {
            let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
            cleaned = regex.stringByReplacingMatches(in: cleaned, options: [], range: range, withTemplate: "https:$1lipslay.ae")
        }

        return Data(cleaned.utf8)
        #endif
    }

    private func send<T: Decodable>(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        bodyData: Data? = nil,
        isAuthEndpoint: Bool = false
    ) async throws -> T {
        let endpointURL = try buildURL(path: path, queryItems: queryItems)
        var request = URLRequest(url: endpointURL)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("ios", forHTTPHeaderField: "X-App-Platform")
        request.setValue("partner-hub", forHTTPHeaderField: "X-Lipslay-App")

        if let token = keychain.readToken(), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        if let bodyData {
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = bodyData
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let urlError as URLError {
            throw PartnerApiError(
                statusCode: urlError.errorCode,
                message: "Network connection unavailable. Showing cached catalog where available."
            )
        } catch {
            throw PartnerApiError(statusCode: 0, message: error.localizedDescription)
        }

        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0

        if statusCode == 401 && !isAuthEndpoint {
            keychain.clearAll()
            throw PartnerApiError(
                statusCode: 401,
                message: "Please sign in to access your Lipslay Partner Hub account."
            )
        }

        guard (200..<300).contains(statusCode) else {
            let serverMessage = Self.extractErrorMessage(from: data)
                ?? "Request failed (HTTP \(statusCode))."
            let quotaInfo = Self.extractQuotaExceededInfo(from: data, statusCode: statusCode)
            throw PartnerApiError(
                statusCode: statusCode,
                message: serverMessage,
                quotaExceeded: quotaInfo.exceeded,
                quotaMetric: quotaInfo.metric,
                suggestedPlanCode: quotaInfo.suggestedPlan
            )
        }

        do {
            let payloadData = data.isEmpty
                ? Data("{\"ok\":true,\"message\":\"Completed successfully.\"}".utf8)
                : Self.sanitizeResponseData(data)
            return try JSONDecoder().decode(T.self, from: payloadData)
        } catch {
            throw PartnerApiError(
                statusCode: statusCode,
                message: "Received an unexpected response format from the server."
            )
        }
    }

    private func sendMultipart<T: Decodable>(
        path: String,
        fileData: Data,
        filename: String,
        fieldName: String,
        mimeType: String,
        extras: [String: String]
    ) async throws -> T {
        let endpointURL = try buildURL(path: path)
        let boundary = "Boundary-\(UUID().uuidString)"
        var request = URLRequest(url: endpointURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("ios", forHTTPHeaderField: "X-App-Platform")
        request.setValue("partner-hub", forHTTPHeaderField: "X-Lipslay-App")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        if let token = keychain.readToken(), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        var body = Data()
        for (key, value) in extras {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n".utf8))
            body.append(Data("\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"\(fieldName)\"; filename=\"\(filename)\"\r\n".utf8))
        body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(fileData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        request.httpBody = body

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let urlError as URLError {
            throw PartnerApiError(
                statusCode: urlError.errorCode,
                message: "Network connection unavailable. Showing cached catalog where available."
            )
        } catch {
            throw PartnerApiError(statusCode: 0, message: error.localizedDescription)
        }

        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0

        if statusCode == 401 {
            keychain.clearAll()
            throw PartnerApiError(
                statusCode: 401,
                message: "Please sign in to access your Lipslay Partner Hub account."
            )
        }

        guard (200..<300).contains(statusCode) else {
            let serverMessage = Self.extractErrorMessage(from: data) ?? "Upload failed (HTTP \(statusCode))."
            let quotaInfo = Self.extractQuotaExceededInfo(from: data, statusCode: statusCode)
            throw PartnerApiError(
                statusCode: statusCode,
                message: serverMessage,
                quotaExceeded: quotaInfo.exceeded,
                quotaMetric: quotaInfo.metric,
                suggestedPlanCode: quotaInfo.suggestedPlan
            )
        }

        do {
            let payloadData = data.isEmpty
                ? Data("{\"ok\":true,\"message\":\"Completed successfully.\"}".utf8)
                : Self.sanitizeResponseData(data)
            return try JSONDecoder().decode(T.self, from: payloadData)
        } catch {
            throw PartnerApiError(
                statusCode: statusCode,
                message: "Received an unexpected response format from the server."
            )
        }
    }

    private static func extractQuotaExceededInfo(
        from data: Data,
        statusCode: Int
    ) -> (exceeded: Bool, metric: String?, suggestedPlan: String?) {
        guard !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (false, nil, nil)
        }

        let nestedData = json["data"] as? [String: Any]

        func readBool(_ key: String) -> Bool {
            for dict in [json, nestedData].compactMap({ $0 }) {
                if let b = dict[key] as? Bool, b { return true }
                if let n = dict[key] as? NSNumber, n.boolValue { return true }
                if let s = dict[key] as? String {
                    let lower = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if lower == "true" || lower == "1" || lower == "yes" {
                        return true
                    }
                }
            }
            return false
        }

        func readString(_ keys: [String]) -> String? {
            for dict in [json, nestedData].compactMap({ $0 }) {
                for k in keys {
                    if let s = dict[k] as? String {
                        let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !clean.isEmpty {
                            return clean
                        }
                    }
                }
            }
            return nil
        }

        let explicitFlag = readBool("quota_exceeded") || readBool("quotaExceeded") || readBool("upgrade_required")
        let errorCode = (readString(["error_code", "code"]) ?? "").lowercased()
        let isCodeQuota = errorCode == "quota_exceeded" || errorCode == "monthly_quota_exceeded" || errorCode == "plan_limit_reached"
        let exceeded = explicitFlag || isCodeQuota || (statusCode == 402 && errorCode.contains("quota"))
        let metric = readString(["quota_metric", "metric", "quota_key", "feature"])
        let suggestedPlan = readString(["suggested_plan", "required_plan", "upgrade_to"])
        return (exceeded, metric, suggestedPlan)
    }

    private static func extractErrorMessage(from data: Data) -> String? {
        guard !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        for key in ["message", "msg", "error"] {
            if let text = json[key] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return text
            }
        }
        if let errors = json["errors"] as? [String: Any] {
            for (_, value) in errors {
                if let list = value as? [String], let first = list.first, !first.isEmpty {
                    return first
                }
                if let single = value as? String, !single.isEmpty {
                    return single
                }
            }
        }
        return nil
    }
}
