import Foundation
import Combine

/// A server-created Stripe top-up intent or hosted checkout session.
struct TopUpIntent {
    let clientSecret: String
    let publishableKey: String
    let paymentIntentId: String
    let customerId: String?
    let ephemeralKey: String?
    let checkoutUrl: String?
    let sessionId: String?

    init(
        clientSecret: String,
        publishableKey: String,
        paymentIntentId: String,
        customerId: String? = nil,
        ephemeralKey: String? = nil,
        checkoutUrl: String? = nil,
        sessionId: String? = nil
    ) {
        self.clientSecret = clientSecret
        self.publishableKey = publishableKey
        self.paymentIntentId = paymentIntentId
        self.customerId = customerId
        self.ephemeralKey = ephemeralKey
        self.checkoutUrl = checkoutUrl
        self.sessionId = sessionId
    }
}

/// Wallet view model (`LOCK-163` parity with `WalletRepository` + `WalletScreens.kt`):
///  - Uses `/account/wallet/topup` (fallback `/wallet/topup` & `/v1/universal/rewards/recharge`)
///  - Confirms via `/account/wallet/topup/confirm` (fallback `/wallet/topup/confirm` & `/v1/universal/rewards/stripe-verify`)
///  - Loads paginated ledger via `/v1/mobile/wallet/statement` (fallback `/wallet/transactions` & `/account/wallet`)
///  - Re-entrancy guard `isConfirmingTopUp` + deduplicated `confirmedIntentKeys` against double-crediting
///  - Saved Cards (`GET /account/payment-methods` + `POST /account/setup-intent`)
///  - Promo Credit, Pending Escrow, Loyalty Points Gem Bar, and Pusher live wallet balance sync.
@MainActor
final class WalletViewModel: ObservableObject {
    static let minTopUpAED: Double = 10
    static let maxTopUpAED: Double = 50_000

    private let api: ApiClient
    private var cancellables = Set<AnyCancellable>()
    private var confirmedIntentKeys: Set<String> = []

    @Published var balance: Double = 0
    @Published var promoBalanceAed: Double = 0
    @Published var bonusBalance: Double = 0
    @Published var pendingEscrowBalance: Double = 0
    @Published var loyaltyPoints: Int = 0
    @Published var loyaltyTierLabel: String = "Silver Gem"
    @Published var currency: String = "AED"
    @Published var stripePublishableKey: String = ""

    @Published var savedCards: [SavedCardItem] = []
    @Published var isLoadingSavedCards = false

    @Published var statement: [WalletLedgerEntry] = []
    @Published private(set) var statementPage: Int = 1
    @Published private(set) var statementLastPage: Int = 1
    @Published private(set) var statementTotal: Int = 0
    @Published var isLoadingMoreStatement = false

    @Published private(set) var isConfirmingTopUp = false
    @Published var isLoading = false
    @Published var error: String?
    @Published var successMessage: String?
    @Published var unseenGiftBannerEntry: WalletLedgerEntry? = nil

    var hasMoreStatement: Bool {
        statementPage < statementLastPage
    }

    /// AED equivalent of loyalty gems (100 Gems = AED 10).
    var loyaltyRedeemableAED: Double {
        Double(loyaltyPoints) * 0.10
    }

    init(api: ApiClient) {
        self.api = api

        // Pusher / Soketi live wallet balance sync (`private-wallet.user.{id}` -> `WalletBalanceUpdated`)
        RealtimeChatClient.shared.walletBalanceSubject
            .receive(on: DispatchQueue.main)
            .sink { [weak self] payload in
                guard let self else { return }
                self.applyBalancePayload(payload)
                Task { await self.fetchStatement() }
            }
            .store(in: &cancellables)
    }

    func validateTopUpAmount(_ amount: Double) -> String? {
        guard !amount.isNaN && !amount.isInfinite else {
            return "Please enter a valid AED amount."
        }
        if amount < Self.minTopUpAED {
            return "Minimum wallet top-up is AED \(Int(Self.minTopUpAED))."
        }
        if amount > Self.maxTopUpAED {
            return "Maximum single top-up is AED 50,000."
        }
        return nil
    }

    func fetchBalance() async {
        guard SessionStore.shared.isLoggedIn else {
            balance = 0
            promoBalanceAed = 0
            bonusBalance = 0
            pendingEscrowBalance = 0
            loyaltyPoints = 0
            savedCards = []
            unseenGiftBannerEntry = nil
            error = nil
            return
        }
        RealtimeChatClient.shared.ensureConnected()
        do {
            let obj = try await api.get("/account/wallet")
            applyBalancePayload(obj)
            self.error = nil
        } catch {
            if let alt = try? await api.get("/wallet/balance") {
                applyBalancePayload(alt)
                self.error = nil
            } else {
                self.error = (error as? ApiError)?.message ?? error.localizedDescription
            }
        }
    }

    func applyBalancePayload(_ root: LipslayJSON) {
        let data = root.json("data").object != nil ? root.json("data") : root
        let walletObj = data.json("wallet")
        let wallet = WalletBalance.fromBalanceObject(data)

        if wallet.balance > 0 || data.object?["balance"] != nil || walletObj.object?["balance"] != nil {
            balance = wallet.balance > 0
                ? wallet.balance
                : data.double("cash_wallet_balance", default: wallet.balance)
        }
        currency = wallet.currency

        let resolvedPromo = data.double(
            "promo_balance_aed",
            default: data.double(
                "promo_wallet_balance",
                default: data.double(
                    "promo_balance",
                    default: data.double(
                        "bonus_balance",
                        default: data.double(
                            "promo_credit",
                            default: walletObj.double(
                                "promo_balance_aed",
                                default: walletObj.double(
                                    "promo_wallet_balance",
                                    default: walletObj.double(
                                        "promo_balance",
                                        default: walletObj.double("bonus_balance", default: promoBalanceAed)
                                    )
                                )
                            )
                        )
                    )
                )
            )
        )
        promoBalanceAed = max(0, resolvedPromo)
        bonusBalance = promoBalanceAed

        pendingEscrowBalance = data.double(
            "pending_escrow",
            default: data.double(
                "pending_escrow_balance",
                default: data.double(
                    "escrow_balance",
                    default: walletObj.double("pending_escrow", default: pendingEscrowBalance)
                )
            )
        )

        let pts = data.int(
            "loyalty_points",
            default: data.int(
                "points",
                default: walletObj.int("loyalty_points", default: loyaltyPoints)
            )
        )
        loyaltyPoints = max(0, pts)
        if loyaltyPoints >= 2500 {
            loyaltyTierLabel = "Royal Diamond"
        } else if loyaltyPoints >= 1000 {
            loyaltyTierLabel = "Gold Gem"
        } else if loyaltyPoints >= 250 {
            loyaltyTierLabel = "Emerald Gem"
        } else {
            loyaltyTierLabel = "Silver Gem"
        }

        let pkCandidates = [
            data.string("stripe_publishable_key"),
            data.string("publishable_key"),
            data.string("pk"),
            root.string("stripe_publishable_key"),
            root.string("publishable_key")
        ]
        if let validPk = pkCandidates.first(where: { StripeService.isValidLivePublishableKey($0) }) {
            stripePublishableKey = validPk
            StripeService.shared.cachePublishableKeyIfValid(validPk)
        }

        let inlineCards = !data.jsonArray("payment_methods").isEmpty
            ? data.jsonArray("payment_methods")
            : data.jsonArray("saved_cards")
        if !inlineCards.isEmpty {
            savedCards = inlineCards.compactMap { SavedCardItem.from($0) }
        }
    }

    // MARK: - Saved Cards (`GET /wallet/payment-methods` + `POST /wallet/setup-intent`)

    func fetchSavedCards() async {
        guard SessionStore.shared.isLoggedIn else {
            savedCards = []
            return
        }
        isLoadingSavedCards = true
        defer { isLoadingSavedCards = false }

        if let res = try? await api.get("/wallet/payment-methods") {
            let data = res.json("data").object != nil ? res.json("data") : res
            let raw = !data.jsonArray("payment_methods").isEmpty
                ? data.jsonArray("payment_methods")
                : (!data.jsonArray("cards").isEmpty ? data.jsonArray("cards") : res.jsonArray("data"))
            let parsed = raw.compactMap { SavedCardItem.from($0) }
            if !parsed.isEmpty || savedCards.isEmpty {
                savedCards = parsed
            }
        }
    }

    func createSetupIntentForSavingCard() async -> TopUpIntent? {
        error = nil
        do {
            let res = try await api.post("/wallet/setup-intent", ["platform": "ios"])
            return extractTopUpIntent(from: res)
        } catch {
            self.error = (error as? ApiError)?.message ?? error.localizedDescription
            return nil
        }
    }

    func attachOrRefreshSavedCard(paymentMethodId: String? = nil) async {
        _ = paymentMethodId
        await fetchSavedCards()
    }

    func removeSavedCard(_ card: SavedCardItem) async {
        error = nil
        do {
            _ = try await api.delete("/wallet/payment-methods/\(card.id)")
            savedCards.removeAll { $0.id == card.id }
        } catch {
            self.error = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    // MARK: - Statement (`/v1/mobile/wallet/statement` -> `/wallet/transactions` -> `/account/wallet`)

    func fetchStatement() async {
        guard SessionStore.shared.isLoggedIn else {
            statement = []
            statementPage = 1
            statementLastPage = 1
            statementTotal = 0
            error = nil
            return
        }
        var succeeded = false
        var lastErr: Error?
        let candidatePaths = [
            "/v1/mobile/wallet/statement?per_page=25&page=1",
            "/wallet/transactions?per_page=25&page=1",
            "/account/wallet"
        ]
        for path in candidatePaths {
            do {
                let obj = try await api.get(path)
                succeeded = true
                if path == "/account/wallet" {
                    applyBalancePayload(obj)
                }
                let parsed = Self.parseStatementPage(obj, page: 1)
                if !parsed.entries.isEmpty || statement.isEmpty {
                    statement = parsed.entries
                    statementPage = parsed.page
                    statementLastPage = max(1, parsed.lastPage)
                    statementTotal = parsed.total
                    evaluateUnseenGiftLedgerBanner(entries: parsed.entries)
                }
                if !parsed.entries.isEmpty {
                    break
                }
            } catch {
                lastErr = error
            }
        }
        if succeeded {
            self.error = nil
        } else if let lastErr {
            self.error = (lastErr as? ApiError)?.message ?? lastErr.localizedDescription
        }
    }

    func loadNextStatementPage() async {
        guard !isLoadingMoreStatement, hasMoreStatement else { return }
        isLoadingMoreStatement = true
        defer { isLoadingMoreStatement = false }
        let nextPage = statementPage + 1

        let paginatedPaths = [
            "/v1/mobile/wallet/statement?per_page=25&page=\(nextPage)",
            "/wallet/transactions?per_page=25&page=\(nextPage)"
        ]
        for path in paginatedPaths {
            if let obj = try? await api.get(path) {
                let parsed = Self.parseStatementPage(obj, page: nextPage)
                if !parsed.entries.isEmpty {
                    statement.append(contentsOf: parsed.entries)
                    statementPage = parsed.page
                    statementLastPage = max(statementPage, parsed.lastPage)
                    if parsed.total > 0 {
                        statementTotal = parsed.total
                    }
                    break
                }
            }
        }
    }

    private static func parseStatementPage(_ json: LipslayJSON, page: Int) -> WalletStatementPage {
        let base = WalletStatementPage.from(json, page: page)
        if !base.entries.isEmpty {
            return base
        }
        let nestedData = json.json("data")
        let fallbackRows: [LipslayJSON]
        if !nestedData.jsonArray("ledger").isEmpty {
            fallbackRows = nestedData.jsonArray("ledger")
        } else if !nestedData.jsonArray("transactions").isEmpty {
            fallbackRows = nestedData.jsonArray("transactions")
        } else if !nestedData.jsonArray("statement").isEmpty {
            fallbackRows = nestedData.jsonArray("statement")
        } else if !nestedData.jsonArray("data").isEmpty {
            fallbackRows = nestedData.jsonArray("data")
        } else if !json.jsonArray("ledger").isEmpty {
            fallbackRows = json.jsonArray("ledger")
        } else if !json.jsonArray("transactions").isEmpty {
            fallbackRows = json.jsonArray("transactions")
        } else if !json.jsonArray("statement").isEmpty {
            fallbackRows = json.jsonArray("statement")
        } else {
            fallbackRows = []
        }
        let meta = json.json("meta").object != nil ? json.json("meta") : nestedData
        let lastPage = meta.int("last_page", default: json.int("last_page", default: page))
        let total = meta.int("total", default: json.int("total", default: fallbackRows.count))
        return WalletStatementPage(
            entries: fallbackRows.map { WalletLedgerEntry.from($0) },
            page: page,
            lastPage: max(page, lastPage),
            total: total
        )
    }

    // MARK: - 1-Time Gift Credit Ledger Dedup (`last_seen_gift_ledger_id` — `LOCK-202`)

    private var lastSeenGiftKey: String {
        let uid = max(0, SessionStore.shared.userId)
        return "wallet_last_seen_gift_ledger_id_u_\(uid)"
    }

    private func evaluateUnseenGiftLedgerBanner(entries: [WalletLedgerEntry]) {
        guard SessionStore.shared.isLoggedIn, SessionStore.shared.userId > 0 else {
            unseenGiftBannerEntry = nil
            return
        }
        guard let newestGift = entries.first(where: { entry in
            guard entry.isCredit, entry.amount > 0 else { return false }
            let haystack = "\(entry.reference ?? "") \(entry.descriptionText)".lowercased()
            return haystack.contains("gift")
                || haystack.contains("promo")
                || haystack.contains("bonus")
                || haystack.contains("reward")
                || haystack.contains("complimentary")
        }) else {
            return
        }

        let ud = UserDefaults.standard
        let savedId = ud.string(forKey: lastSeenGiftKey) ?? ""
        let candidateId = newestGift.transactionId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidateId.isEmpty else { return }

        if savedId == candidateId {
            return
        }
        if let savedInt = Int64(savedId), let candInt = Int64(candidateId), candInt <= savedInt {
            return
        }

        // Persist immediately so this gift ledger entry is surfaced at most once (`LOCK-202` dedup)
        ud.set(candidateId, forKey: lastSeenGiftKey)
        unseenGiftBannerEntry = newestGift
    }

    func dismissUnseenGiftBanner() {
        if let entry = unseenGiftBannerEntry {
            let candidateId = entry.transactionId.trimmingCharacters(in: .whitespacesAndNewlines)
            if !candidateId.isEmpty {
                UserDefaults.standard.set(candidateId, forKey: lastSeenGiftKey)
            }
        }
        unseenGiftBannerEntry = nil
    }

    // MARK: - Top-Up Creation (`/account/wallet/topup` -> `/wallet/topup` -> `/v1/universal/rewards/recharge`)

    func createTopUpIntent(
        amount: Double,
        purpose: String = "wallet_topup",
        paymentMethodId: String? = nil,
        saveCard: Bool = false
    ) async -> TopUpIntent? {
        error = nil
        if purpose == "wallet_topup", let validationErr = validateTopUpAmount(amount) {
            error = validationErr
            return nil
        }
        guard amount > 0 && amount <= Self.maxTopUpAED else {
            error = "Amount must be between AED 10 and AED 50,000."
            return nil
        }

        isLoading = true
        defer { isLoading = false }

        var commonBody: [String: Any] = [
            "amount": amount,
            "amount_aed": amount,
            "currency": "aed",
            "payment_method": (paymentMethodId?.isEmpty == false) ? "card_direct" : "stripe",
            "purpose": purpose
        ]
        if let pmId = paymentMethodId, !pmId.isEmpty {
            commonBody["payment_method_id"] = pmId
        }
        if saveCard {
            commonBody["save_card"] = true
        }

        let endpoints = [
            "/account/wallet/topup",
            "/wallet/topup",
            "/v1/universal/rewards/recharge"
        ]

        var lastErrorMessage: String?
        for path in endpoints {
            do {
                let res = try await api.postOnce(path, commonBody)
                if let intent = extractTopUpIntent(from: res) {
                    return intent
                }
                // Direct synchronous completion when `payment_method_id` succeeded without 3DS
                let data = res.json("data").object != nil ? res.json("data") : res
                let status = data.string("status", default: res.string("status")).lowercased()
                if status == "succeeded" || status == "paid" || res.bool("credited") {
                    let pi = data.string("payment_intent_id", default: res.string("payment_intent_id", default: "direct_\(Int(Date().timeIntervalSince1970))"))
                    return TopUpIntent(
                        clientSecret: "",
                        publishableKey: stripePublishableKey,
                        paymentIntentId: pi
                    )
                }
            } catch {
                lastErrorMessage = (error as? ApiError)?.message ?? error.localizedDescription
            }
        }

        if self.error == nil {
            self.error = lastErrorMessage ?? "Stripe live checkout is temporarily unavailable."
        }
        return nil
    }

    func extractTopUpIntent(from root: LipslayJSON) -> TopUpIntent? {
        let obj = root.json("data").object != nil ? root.json("data") : root

        let pkCandidates = [
            obj.string("stripe_publishable_key"),
            obj.string("publishable_key"),
            obj.string("publishableKey"),
            obj.string("pk"),
            root.string("stripe_publishable_key"),
            root.string("publishable_key"),
            root.string("pk"),
            stripePublishableKey
        ]
        let pk = pkCandidates.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? ""

        if !pk.isEmpty && !StripeService.isValidLivePublishableKey(pk) {
            self.error = "Non-live Stripe key rejected. Live Stripe configuration is required."
            return nil
        }
        if StripeService.isValidLivePublishableKey(pk) {
            stripePublishableKey = pk
            StripeService.shared.cachePublishableKeyIfValid(pk)
        }

        let secretCandidates = [
            obj.string("client_secret"),
            obj.string("payment_intent_client_secret"),
            obj.string("paymentIntentClientSecret"),
            obj.string("setup_intent_client_secret"),
            root.string("client_secret"),
            root.string("payment_intent_client_secret"),
            root.string("setup_intent_client_secret")
        ]
        let cs = secretCandidates.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? ""

        let checkoutCandidates = [
            obj.string("checkout_url"),
            obj.string("stripe_checkout_url"),
            obj.string("payment_url"),
            obj.string("url"),
            root.string("checkout_url"),
            root.string("stripe_checkout_url")
        ]
        let checkoutUrl = checkoutCandidates.first(where: { $0.lowercased().hasPrefix("http") })

        guard !cs.isEmpty || checkoutUrl != nil else {
            return nil
        }

        let derivedPi = cs.components(separatedBy: "_secret_").first ?? ""
        let piCandidates = [
            obj.string("payment_intent_id"),
            obj.string("paymentIntentId"),
            obj.string("intent_id"),
            obj.string("id"),
            root.string("payment_intent_id"),
            derivedPi
        ]
        let pi = piCandidates.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? ""

        let customerCandidates = [
            obj.string("customer_id"),
            obj.string("stripe_customer_id"),
            obj.string("customer"),
            root.string("customer_id")
        ]
        let customerId = customerCandidates.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })

        let ephCandidates = [
            obj.string("ephemeral_key"),
            obj.string("ephemeralKey"),
            obj.string("ephemeral_key_secret"),
            root.string("ephemeral_key")
        ]
        let ephemeralKey = ephCandidates.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })

        let sessionCandidates = [
            obj.string("session_id"),
            obj.string("stripe_session_id"),
            obj.string("checkout_session_id"),
            root.string("session_id")
        ]
        let sessionId = sessionCandidates.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })

        return TopUpIntent(
            clientSecret: cs,
            publishableKey: pk,
            paymentIntentId: pi,
            customerId: customerId,
            ephemeralKey: ephemeralKey,
            checkoutUrl: checkoutUrl,
            sessionId: sessionId
        )
    }

    // MARK: - Top-Up Confirmation with Re-Entrancy Guard (`isConfirmingTopUp`)

    @discardableResult
    func confirmTopUp(intentId: String, sessionId: String? = nil, amount: Double? = nil) async -> Bool {
        let dedupKey = !intentId.isEmpty ? intentId : (sessionId ?? "")
        if !dedupKey.isEmpty && confirmedIntentKeys.contains(dedupKey) {
            await fetchBalance()
            return true
        }
        guard !isConfirmingTopUp else { return false }
        isConfirmingTopUp = true
        defer { isConfirmingTopUp = false }

        var verifyBody: [String: Any] = [:]
        if !intentId.isEmpty {
            verifyBody["payment_intent_id"] = intentId
        }
        if let sid = sessionId, !sid.isEmpty {
            verifyBody["session_id"] = sid
        }
        if let amount, amount > 0 {
            verifyBody["amount"] = amount
        }

        let confirmEndpoints = [
            "/account/wallet/topup/confirm",
            "/wallet/topup/confirm",
            "/v1/universal/rewards/stripe-verify"
        ]

        var verified = false
        var lastError: Error?
        for endpoint in confirmEndpoints {
            do {
                let res = try await api.postOnce(endpoint, verifyBody)
                applyBalancePayload(res)
                verified = true
                break
            } catch {
                lastError = error
            }
        }

        if verified {
            if !dedupKey.isEmpty {
                confirmedIntentKeys.insert(dedupKey)
            }
            successMessage = "Wallet recharged successfully!"
            self.error = nil
        } else if let lastError {
            self.error = (lastError as? ApiError)?.message ?? lastError.localizedDescription
        }

        await fetchBalance()
        await fetchStatement()
        return verified
    }

    /// P2P Wallet Transfer (`/account/wallet/send`).
    func sendMoney(recipient: String, amount: Double, note: String) async -> Bool {
        let cleanRecipient = recipient.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanRecipient.isEmpty else {
            error = "Please enter the recipient's phone number or email."
            return false
        }
        guard amount > 0 else {
            error = "Please enter an amount greater than AED 0."
            return false
        }
        isLoading = true
        error = nil
        successMessage = nil
        defer { isLoading = false }
        do {
            let res = try await api.post("/account/wallet/send", [
                "recipient": cleanRecipient,
                "amount": amount,
                "note": note.trimmingCharacters(in: .whitespacesAndNewlines)
            ])
            successMessage = res.string("message").isEmpty
                ? "Sent AED \(Money.format(amount)) successfully!"
                : res.string("message")
            await fetchBalance()
            await fetchStatement()
            return true
        } catch {
            self.error = (error as? ApiError)?.message ?? error.localizedDescription
            return false
        }
    }

    /// Redeem Gift Card or Promo Voucher (`/account/wallet/redeem`).
    func redeemCode(_ code: String) async -> Bool {
        let clean = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !clean.isEmpty else {
            error = "Please enter a voucher or gift card code."
            return false
        }
        isLoading = true
        error = nil
        successMessage = nil
        defer { isLoading = false }
        do {
            let res = try await api.post("/account/wallet/redeem", ["code": clean])
            successMessage = res.string("message").isEmpty
                ? "Code \(clean) redeemed to your wallet!"
                : res.string("message")
            await fetchBalance()
            await fetchStatement()
            return true
        } catch {
            self.error = (error as? ApiError)?.message ?? error.localizedDescription
            return false
        }
    }
}
