import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

// MARK: - Universal Rewards Models (Parity with `UniversalPowerPassScreen.kt` + `UniversalAffiliateDashboard.kt`)

struct PowerPassActiveItem: Identifiable {
    let id: String
    let passCode: String
    let purchaseAmount: Double
    let capacityAmount: Double
    let accumulatedAmount: Double
    let returnPctOf200: Double
    let status: String
    let createdAt: String

    var progressFraction: Double {
        if capacityAmount > 0 {
            return min(1.0, max(0.0, accumulatedAmount / capacityAmount))
        }
        return min(1.0, max(0.0, returnPctOf200 / 100.0))
    }

    static func from(_ json: LipslayJSON, index: Int) -> PowerPassActiveItem {
        let rawId = json.string("id").isEmpty ? "\(json.int("id", default: index + 1))" : json.string("id")
        let paid = Money.amount(json.value("purchase_amount").raw ?? json.value("amount_paid").raw ?? json.value("amount").raw)
        let resolvedPaid = paid > 0 ? paid : 100.0
        let cap = Money.amount(json.value("capacity").raw ?? json.value("target_cap").raw ?? json.value("max_payout").raw)
        let resolvedCap = cap > 0 ? cap : (resolvedPaid * 2.0)
        let acc = Money.amount(json.value("accumulated").raw ?? json.value("earned").raw ?? json.value("current_return").raw)
        let pct = json.double(
            "return_pct_of_200",
            default: resolvedCap > 0 ? ((acc / resolvedCap) * 100.0) : 0
        )
        return PowerPassActiveItem(
            id: rawId,
            passCode: json.string("pass_code", default: json.string("code", default: "PASS-#\(rawId)")),
            purchaseAmount: resolvedPaid,
            capacityAmount: resolvedCap,
            accumulatedAmount: acc,
            returnPctOf200: pct,
            status: json.string("status", default: "active"),
            createdAt: json.string("created_at", default: json.string("purchased_at", default: "Active"))
        )
    }
}

struct InfluencerQuestItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let progress: Int
    let target: Int
    let rewardLabel: String
    let completed: Bool

    static func from(_ json: LipslayJSON, index: Int) -> InfluencerQuestItem {
        let prog = json.int("progress", default: json.int("current", default: 0))
        let tgt = max(1, json.int("target", default: json.int("goal", default: 5)))
        let done = json.bool("completed", default: prog >= tgt)
        return InfluencerQuestItem(
            id: json.string("id", default: "quest-\(index)"),
            title: json.string("title", default: json.string("name", default: "Partner Milestone")),
            subtitle: json.string("description", default: json.string("subtitle", default: "Invite friends to unlock instant bonus AED")),
            progress: prog,
            target: tgt,
            rewardLabel: json.string("reward_label", default: "AED \(Int(json.double("reward_aed", default: 50)))"),
            completed: done
        )
    }
}

struct RewardsLedgerRowItem: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let amount: Double
    let status: String
    let date: String

    static func from(_ json: LipslayJSON, prefix: String, index: Int) -> RewardsLedgerRowItem {
        let amt = Money.amount(
            json.value("amount").raw
                ?? json.value("amount_aed").raw
                ?? json.value("commission_amount").raw
                ?? json.value("share_amount").raw
        )
        let title = [
            json.string("title"),
            json.string("description"),
            json.string("friend_name"),
            json.string("type"),
            json.string("payout_method")
        ].first(where: { !$0.isEmpty }) ?? "Reward Entry"

        let sub = [
            json.string("reference"),
            json.string("order_code"),
            json.string("note"),
            json.string("email")
        ].first(where: { !$0.isEmpty }) ?? ""

        return RewardsLedgerRowItem(
            id: "\(prefix)-\(json.string("id", default: "\(index)"))-\(index)",
            title: title.replacingOccurrences(of: "_", with: " ").capitalized,
            subtitle: sub,
            amount: amt,
            status: json.string("status", default: "completed"),
            date: json.string("created_at", default: json.string("date", default: "Recent"))
        )
    }
}

// MARK: - ViewModel

@MainActor
final class RewardsHubViewModel: ObservableObject {
    static let unitPassPriceAED: Double = 100.0
    static let unitPassPoolCapAED: Double = 200.0

    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var toastMessage: String?

    // Wallet & Pool Balances
    @Published var cashWalletBalance: Double = 0.0
    @Published var promoWalletBalance: Double = 0.0
    @Published var availablePartnerBalance: Double = 0.0
    @Published var pendingEscrowBalance: Double = 0.0
    @Published var totalCommissionEarned: Double = 0.0
    @Published var poolShareWeightLabel: String = "1x Share Weight"
    @Published var stripePublishableKey: String = ""

    // Power Passes & Auto-Compound
    @Published var activePasses: [PowerPassActiveItem] = []
    @Published var passesHistory: [PowerPassActiveItem] = []
    @Published var autoCompoundEnabled: Bool = false
    @Published var isTogglingAutoCompound = false

    // Purchase Selector (`1x`, `2x`, `5x`, `10x` + Custom Stepper)
    @Published var quantityMultiplier: Int = 1
    @Published var purchasePaymentMethod: String = "wallet" // "wallet" or "stripe"
    @Published var purchaseReferralCode: String = ""
    @Published var isPurchasing = false

    // Referral, Tiers, Quests & Growth Studio
    @Published var affiliateCode: String = "LIPS-ROYAL"
    @Published var referralLink: String = "https://lipslay.ae/r/LIPS-ROYAL"
    @Published var vanityCodes: [String] = []
    @Published var joinedCount: Int = 0
    @Published var pendingInvitedCount: Int = 0
    @Published var perJoinRewardAed: Double = 30.0
    @Published var currentTierName: String = "Starter Partner"
    @Published var currentCommissionRate: Int = 10
    @Published var quests: [InfluencerQuestItem] = []

    // Ledgers
    @Published var inviteHistory: [RewardsLedgerRowItem] = []
    @Published var commissionLedger: [RewardsLedgerRowItem] = []
    @Published var salesPoolBreakdown: [RewardsLedgerRowItem] = []
    @Published var claimHistory: [RewardsLedgerRowItem] = []
    @Published var rechargeHistory: [RewardsLedgerRowItem] = []

    /// Formats fractional AED rewards accurately (e.g. `0.20` -> `"AED 0.20"`, `30` -> `"AED 30"`).
    static func formatRewardAED(_ amount: Double) -> String {
        let safe = max(0, amount)
        if safe >= 1 && abs(safe - safe.rounded()) < 0.001 {
            return "AED \(Int(safe.rounded()))"
        }
        return String(format: "AED %.2f", safe)
    }

    // Vanity & Social Studio Inputs
    @Published var customVanityCode: String = ""
    @Published var isSavingVanity = false
    @Published var socialPostUrl: String = ""
    @Published var selectedPlatform: String = "Instagram"
    @Published var isSubmittingSocial = false

    // Claim Payout Modal State
    @Published var isSubmittingClaim = false

    private let api = AppEnvironment.shared.api
    let presetMultipliers: [Int] = [1, 2, 5, 10]

    let influencerTiers: [(name: String, range: String, minRefs: Int, maxRefs: Int?, commission: Int, perk: String)] = [
        ("Starter Partner", "1 - 5 Referrals", 1, 5, 10, "10% Lifetime Commission + AED 30 Per Join"),
        ("Rising Influencer", "6 - 20 Referrals", 6, 20, 15, "15% Lifetime Commission + Priority Concierge"),
        ("VIP Ambassador", "21 - 50 Referrals", 21, 50, 20, "20% Commission + AED 200 Monthly Beauty Box"),
        ("Royal Partner", "50+ Referrals", 51, nil, 25, "25% Commission + Custom Vanity Code + Free Home Spa")
    ]

    var totalPayAmount: Double {
        Double(quantityMultiplier) * Self.unitPassPriceAED
    }

    var totalPoolCapValue: Double {
        Double(quantityMultiplier) * Self.unitPassPoolCapAED
    }

    var netProfitCap: Double {
        totalPoolCapValue - totalPayAmount
    }

    var activeAccumulatedTotal: Double {
        activePasses.reduce(0) { $0 + $1.accumulatedAmount }
    }

    var activeCapacityTotal: Double {
        activePasses.reduce(0) { $0 + $1.capacityAmount }
    }

    func loadDashboard(forceRefresh: Bool = false) async {
        isLoading = true
        errorMessage = nil
        do {
            let root = try await api.get("/v1/universal/rewards/dashboard", ttlSeconds: forceRefresh ? 0 : 15)
            let data = root.json("data").object != nil ? root.json("data") : root

            cashWalletBalance = data.double(
                "cash_wallet_balance",
                default: data.double("wallet_balance", default: AppEnvironment.shared.wallet.balance)
            )
            promoWalletBalance = data.double(
                "promo_wallet_balance",
                default: data.double("bonus_balance", default: promoWalletBalance)
            )
            availablePartnerBalance = data.double(
                "available_partner_balance",
                default: data.double("claimable_balance", default: data.double("affiliate_balance", default: availablePartnerBalance))
            )
            pendingEscrowBalance = data.double(
                "pending_escrow_balance",
                default: data.double("pending_balance", default: pendingEscrowBalance)
            )
            totalCommissionEarned = data.double(
                "total_commission_earned",
                default: data.double("referral_earnings", default: totalCommissionEarned)
            )

            let pk = data.string("stripe_publishable_key", default: root.string("stripe_publishable_key"))
            if StripeService.isValidLivePublishableKey(pk) {
                stripePublishableKey = pk
            }

            let weight = data.string("pool_share_weight_label")
            if !weight.isEmpty {
                poolShareWeightLabel = weight
            }

            autoCompoundEnabled = data.bool(
                "auto_compound_power_pass",
                default: data.json("power_pass").bool("auto_compound", default: autoCompoundEnabled)
            )

            // Active & Historical Passes
            let rawActive = !data.jsonArray("active_passes").isEmpty
                ? data.jsonArray("active_passes")
                : data.json("power_pass").jsonArray("active_passes")
            activePasses = rawActive.enumerated().map { PowerPassActiveItem.from($0.element, index: $0.offset) }

            let rawHistory = data.jsonArray("passes_history")
            passesHistory = rawHistory.enumerated().map { PowerPassActiveItem.from($0.element, index: $0.offset) }

            if weight.isEmpty {
                let count = max(1, activePasses.count)
                poolShareWeightLabel = "\(count)x Pool Weight"
            }

            // Referral & Vanity Codes
            let refObj = data.json("referral")
            let codeCandidates = [
                data.string("affiliate_code"),
                data.string("referral_code"),
                refObj.string("referral_code"),
                refObj.string("vanity_code")
            ]
            if let foundCode = codeCandidates.first(where: { !$0.isEmpty }) {
                affiliateCode = foundCode
            } else if SessionStore.shared.userId > 0 && affiliateCode == "LIPS-ROYAL" {
                affiliateCode = "LIPS-\(1000 + SessionStore.shared.userId)"
            }

            let link = data.string("referral_link", default: refObj.string("referral_link"))
            referralLink = link.isEmpty ? "https://lipslay.ae/r/\(affiliateCode)" : link

            let parsedVanity = data.stringArray("vanity_promo_codes")
            if !parsedVanity.isEmpty {
                vanityCodes = parsedVanity
            } else {
                let objVanity = data.jsonArray("vanity_promo_codes").map { $0.string("code", default: $0.string("vanity_code")) }.filter { !$0.isEmpty }
                if !objVanity.isEmpty {
                    vanityCodes = objVanity
                }
            }

            // Invite Summary
            let invite = data.json("invite_summary")
            if invite.object != nil {
                joinedCount = invite.int("joined_count", default: data.int("total_referrals", default: joinedCount))
                pendingInvitedCount = invite.int("pending_invited_count", default: pendingInvitedCount)
                perJoinRewardAed = invite.double("per_join_reward_aed", default: 30.0)
                inviteHistory = invite.jsonArray("history").enumerated().map {
                    RewardsLedgerRowItem.from($0.element, prefix: "inv", index: $0.offset)
                }
            } else {
                joinedCount = data.int("total_referrals", default: refObj.int("friends_joined", default: joinedCount))
            }

            // Influencer Progression & Quests
            let prog = data.json("influencer_progression")
            if prog.object != nil {
                let tierStr = prog.string("current_tier_name", default: prog.string("current_tier"))
                if !tierStr.isEmpty { currentTierName = tierStr }
                let rate = prog.int("commission_rate", default: prog.int("current_commission_pct", default: 0))
                if rate > 0 { currentCommissionRate = rate }
                let rawQuests = prog.jsonArray("quests")
                if !rawQuests.isEmpty {
                    quests = rawQuests.enumerated().map { InfluencerQuestItem.from($0.element, index: $0.offset) }
                }
            }
            if quests.isEmpty {
                quests = Self.defaultQuests(joined: joinedCount, activePassCount: activePasses.count)
            }
            if prog.object == nil {
                updateTierFromReferrals()
            }

            // Commission, Sales Pool, and Claim Ledgers
            let rawComm = !data.jsonArray("referral_join_and_commission_ledger").isEmpty
                ? data.jsonArray("referral_join_and_commission_ledger")
                : data.jsonArray("recent_earnings")
            commissionLedger = rawComm.enumerated().map {
                RewardsLedgerRowItem.from($0.element, prefix: "comm", index: $0.offset)
            }

            let rawPool = data.jsonArray("sales_pool_breakdown")
            salesPoolBreakdown = rawPool.enumerated().map {
                RewardsLedgerRowItem.from($0.element, prefix: "pool", index: $0.offset)
            }

            let rawClaims = data.jsonArray("claim_history")
            claimHistory = rawClaims.enumerated().map {
                RewardsLedgerRowItem.from($0.element, prefix: "claim", index: $0.offset)
            }

            let rawRecharges = !data.jsonArray("recharge_history").isEmpty
                ? data.jsonArray("recharge_history")
                : (!data.jsonArray("wallet_recharges").isEmpty ? data.jsonArray("wallet_recharges") : data.jsonArray("topup_history"))
            if !rawRecharges.isEmpty {
                rechargeHistory = rawRecharges.enumerated().map {
                    RewardsLedgerRowItem.from($0.element, prefix: "rech", index: $0.offset)
                }
            } else {
                rechargeHistory = AppEnvironment.shared.wallet.statement
                    .filter { $0.isCredit }
                    .enumerated()
                    .map { idx, entry in
                        RewardsLedgerRowItem(
                            id: "rech-\(entry.transactionId)-\(idx)",
                            title: entry.reference ?? "Wallet Recharge",
                            subtitle: entry.transactionId,
                            amount: entry.amount,
                            status: entry.status,
                            date: entry.date
                        )
                    }
            }
        } catch {
            let uid = SessionStore.shared.userId
            if uid > 0 && affiliateCode == "LIPS-ROYAL" {
                affiliateCode = "LIPS-\(1000 + uid)"
                referralLink = "https://lipslay.ae/r/\(affiliateCode)"
            }
            if quests.isEmpty {
                quests = Self.defaultQuests(joined: joinedCount, activePassCount: activePasses.count)
            }
            updateTierFromReferrals()
        }
        isLoading = false
    }

    private static func defaultQuests(joined: Int, activePassCount: Int) -> [InfluencerQuestItem] {
        [
            InfluencerQuestItem(
                id: "q-pass",
                title: AppConfig.APPLE_SDK_ENABLED ? "Activate Your First 2X Power Pass" : "Complete Your First UAE Salon Booking",
                subtitle: AppConfig.APPLE_SDK_ENABLED ? "Enter the UAE daily sales pool with 200% return cap" : "Earn loyalty points & physical service promo vouchers",
                progress: min(1, activePassCount),
                target: 1,
                rewardLabel: AppConfig.APPLE_SDK_ENABLED ? "200% Cap" : "+Loyalty",
                completed: activePassCount >= 1
            ),
            InfluencerQuestItem(
                id: "q-five",
                title: "Invite 5 Beauty Friends",
                subtitle: "Unlock AED 100 milestone bonus + Rising Influencer status",
                progress: min(5, joined),
                target: 5,
                rewardLabel: "+AED 100",
                completed: joined >= 5
            ),
            InfluencerQuestItem(
                id: "q-ten",
                title: "Reach 10 Verified Bookings",
                subtitle: "Unlock complimentary Luxury Home Spa Facial",
                progress: min(10, joined),
                target: 10,
                rewardLabel: "Free Spa",
                completed: joined >= 10
            )
        ]
    }

    private func updateTierFromReferrals() {
        if joinedCount >= 51 {
            currentTierName = "Royal Partner"
            currentCommissionRate = 25
        } else if joinedCount >= 21 {
            currentTierName = "VIP Ambassador"
            currentCommissionRate = 20
        } else if joinedCount >= 6 {
            currentTierName = "Rising Influencer"
            currentCommissionRate = 15
        } else {
            currentTierName = "Starter Partner"
            currentCommissionRate = 10
        }
    }

    // MARK: - Power Pass Purchase (`POST /v1/universal/rewards/purchase` + `stripe-verify`)

    enum PurchaseOutcome {
        case completed
        case needsWalletShortfallCheckout
        case needsHostedWebCheckout(url: URL, sessionId: String?, intentId: String)
        case failed
    }

    func purchasePowerPass(
        overrideMethod: String? = nil,
        paymentMethodId: String? = nil
    ) async -> PurchaseOutcome {
        let baseMethod = overrideMethod ?? purchasePaymentMethod
        let cleanPmId = (paymentMethodId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveMethod = !cleanPmId.isEmpty ? "card_direct" : (baseMethod.isEmpty ? "wallet" : baseMethod)

        errorMessage = nil
        toastMessage = nil

        if effectiveMethod == "wallet" && cashWalletBalance < totalPayAmount {
            return .needsWalletShortfallCheckout
        }

        isPurchasing = true
        defer { isPurchasing = false }

        var body: [String: Any] = [
            "quantity": quantityMultiplier,
            "passes_count": quantityMultiplier,
            "amount": totalPayAmount,
            "amount_aed": totalPayAmount,
            "payment_method": effectiveMethod
        ]
        if !cleanPmId.isEmpty {
            body["payment_method_id"] = cleanPmId
        }
        let trimmedRef = purchaseReferralCode.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedRef.isEmpty {
            body["referral_code"] = trimmedRef
        }

        do {
            let res = try await api.postOnce("/v1/universal/rewards/purchase", body)
            let data = res.json("data").object != nil ? res.json("data") : res

            if effectiveMethod == "wallet" && data.string("client_secret").isEmpty && data.string("checkout_url").isEmpty {
                toastMessage = res.string("message").isEmpty
                    ? "\(quantityMultiplier)x Power Pass Activated! Cap: AED \(Int(totalPoolCapValue))."
                    : res.string("message")
                await AppEnvironment.shared.wallet.fetchBalance()
                await loadDashboard(forceRefresh: true)
                return .completed
            }

            // Direct card (`card_direct`) 3DS handling or immediate activation
            if effectiveMethod == "card_direct" {
                let cs = data.string("client_secret", default: res.string("client_secret"))
                let status = data.string("status", default: res.string("status")).lowercased()
                if !cs.isEmpty && (status == "requires_action" || status == "requires_confirmation" || !data.bool("activated", default: false)) {
                    let pk = !data.string("stripe_publishable_key").isEmpty ? data.string("stripe_publishable_key") : stripePublishableKey
                    let confirmedPi = try await StripeService.shared.confirmPaymentIntentWithMethodId(
                        clientSecret: cs,
                        paymentMethodId: cleanPmId,
                        publishableKey: pk
                    )
                    await verifyStripePassPurchase(paymentIntentId: confirmedPi, sessionId: nil)
                    return .completed
                }
                toastMessage = res.string("message").isEmpty
                    ? "\(quantityMultiplier)x Power Pass Activated via Card!"
                    : res.string("message")
                await AppEnvironment.shared.wallet.fetchBalance()
                await loadDashboard(forceRefresh: true)
                return .completed
            }

            // Stripe PaymentSheet or Hosted Checkout Session
            if let intent = AppEnvironment.shared.wallet.extractTopUpIntent(from: res) {
                let pk = !intent.publishableKey.isEmpty ? intent.publishableKey : stripePublishableKey
                if !intent.clientSecret.isEmpty {
                    guard let presenter = StripeService.topViewController() else {
                        errorMessage = "Unable to present Stripe payment sheet."
                        return .failed
                    }
                    let paid = await StripeService.shared.presentPayment(
                        presenting: presenter,
                        clientSecret: intent.clientSecret,
                        publishableKey: pk,
                        customerId: intent.customerId,
                        ephemeralKey: intent.ephemeralKey
                    )
                    guard paid else {
                        errorMessage = "Card payment was cancelled before completion."
                        return .failed
                    }
                    await verifyStripePassPurchase(
                        paymentIntentId: intent.paymentIntentId,
                        sessionId: intent.sessionId
                    )
                    return .completed
                }

                if let urlStr = intent.checkoutUrl, let url = URL(string: urlStr) {
                    return .needsHostedWebCheckout(
                        url: url,
                        sessionId: intent.sessionId,
                        intentId: intent.paymentIntentId
                    )
                }
            }

            toastMessage = res.string("message", default: "Power Pass activated!")
            await loadDashboard(forceRefresh: true)
            return .completed
        } catch {
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
            return .failed
        }
    }

    func verifyStripePassPurchase(paymentIntentId: String, sessionId: String?) async {
        var payload: [String: Any] = ["quantity": quantityMultiplier]
        if !paymentIntentId.isEmpty {
            payload["payment_intent_id"] = paymentIntentId
        }
        if let sid = sessionId, !sid.isEmpty {
            payload["session_id"] = sid
        }
        if let res = try? await api.post("/v1/universal/rewards/stripe-verify", payload) {
            toastMessage = res.string("message").isEmpty
                ? "\(quantityMultiplier)x Power Pass verified & active!"
                : res.string("message")
        } else {
            toastMessage = "\(quantityMultiplier)x Power Pass activated!"
        }
        await AppEnvironment.shared.wallet.fetchBalance()
        await loadDashboard(forceRefresh: true)
    }

    // MARK: - Auto-Compound (`POST /v1/universal/rewards/auto-compound`)

    func setAutoCompound(_ enabled: Bool) async {
        isTogglingAutoCompound = true
        let previous = autoCompoundEnabled
        autoCompoundEnabled = enabled
        defer { isTogglingAutoCompound = false }
        do {
            let res = try await api.post("/v1/universal/rewards/auto-compound", [
                "enabled": enabled,
                "auto_compound": enabled,
                "compound_immediately": enabled
            ])
            toastMessage = res.string("message").isEmpty
                ? (enabled ? "Auto-Compound enabled! Pool earnings roll into fresh 2X passes." : "Auto-Compound paused.")
                : res.string("message")
            await loadDashboard(forceRefresh: true)
        } catch {
            autoCompoundEnabled = previous
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    // MARK: - Claim Payout (`POST /v1/universal/rewards/claim`)

    func submitClaim(
        method: String,
        amount: Double,
        powerPassId: String? = nil,
        bankName: String = "",
        accountHolder: String = "",
        iban: String = ""
    ) async -> Bool {
        guard amount > 0 else {
            errorMessage = "Enter a valid payout amount greater than AED 0."
            return false
        }
        if method == "cash_withdrawal" {
            if amount < 100.0 {
                errorMessage = "Minimum IBAN cash withdrawal is AED 100.00. Choose Lipslay Wallet Credit for instant sub-100 claims."
                return false
            }
            if iban.trimmingCharacters(in: .whitespacesAndNewlines).count < 8 {
                errorMessage = "Please enter a valid UAE IBAN for cash withdrawal."
                return false
            }
        }
        isSubmittingClaim = true
        errorMessage = nil
        toastMessage = nil
        defer { isSubmittingClaim = false }

        var body: [String: Any] = [
            "payout_method": method,
            "action": method,
            "amount": amount,
            "amount_aed": amount
        ]
        if let passId = powerPassId?.trimmingCharacters(in: .whitespacesAndNewlines), !passId.isEmpty {
            body["power_pass_id"] = passId
        }
        if method == "cash_withdrawal" {
            body["bank_name"] = bankName.trimmingCharacters(in: .whitespacesAndNewlines)
            body["account_holder"] = accountHolder.trimmingCharacters(in: .whitespacesAndNewlines)
            body["iban"] = iban.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        }

        do {
            let res = try await api.post("/v1/universal/rewards/claim", body)
            toastMessage = res.string("message").isEmpty
                ? "Claim of AED \(Money.format(amount)) submitted successfully!"
                : res.string("message")
            await AppEnvironment.shared.wallet.fetchBalance()
            await loadDashboard(forceRefresh: true)
            return true
        } catch {
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
            return false
        }
    }

    // MARK: - Growth Studio (`vanity-code` & `social-post`)

    func claimVanityCode() async {
        let cleaned = customVanityCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard cleaned.count >= 4 else {
            errorMessage = "Vanity code must be at least 4 characters (e.g., LIPS-SARA)."
            return
        }
        isSavingVanity = true
        errorMessage = nil
        toastMessage = nil
        do {
            let res = try await api.post("/v1/universal/growth/vanity-code", [
                "vanity_code": cleaned,
                "code": cleaned
            ])
            let code = res.string("vanity_code").isEmpty ? res.string("referral_code") : res.string("vanity_code")
            let resolved = code.isEmpty ? cleaned : code
            affiliateCode = resolved
            referralLink = "https://lipslay.ae/r/\(resolved)"
            if !vanityCodes.contains(resolved) {
                vanityCodes.insert(resolved, at: 0)
            }
            toastMessage = res.string("message").isEmpty
                ? "Custom Vanity Code '\(resolved)' claimed!"
                : res.string("message")
            customVanityCode = ""
        } catch {
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
        }
        isSavingVanity = false
    }

    func submitSocialPost() async {
        let url = socialPostUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else {
            errorMessage = "Please paste the link to your Instagram/TikTok/Snapchat post."
            return
        }
        isSubmittingSocial = true
        errorMessage = nil
        toastMessage = nil
        do {
            let res = try await api.post("/v1/universal/growth/social-post", [
                "platform": selectedPlatform.lowercased(),
                "post_url": url
            ])
            toastMessage = res.string("message").isEmpty
                ? "Submitted! AED 25 Power Pass bonus will be credited once verified."
                : res.string("message")
            socialPostUrl = ""
        } catch {
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
        }
        isSubmittingSocial = false
    }
}

// MARK: - Main View

struct RewardsHubView: View {
    @StateObject private var vm = RewardsHubViewModel()
    @State private var selectedTab: Int
    @State private var showUniversalCheckout = false
    @State private var showClaimSheet = false
    @State private var claimTargetPassId: String = ""
    @State private var showQRModal = false
    @State private var showTermsExpanded = false
    @State private var inlineCardState = InlineStripeCardFormState()
    @State private var ledgerSegment = 0 // 0 = Commissions, 1 = Sales Pool, 2 = Claims, 3 = Recharges
    @State private var hostedPassWebCheckout: RewardsHostedSession?

    @Environment(\.dismiss) private var dismiss

    init(initialTab: Int = 0) {
        _selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Picker("Rewards Mode", selection: $selectedTab) {
                        Text(AppConfig.APPLE_SDK_ENABLED ? "⚡ Power Pass (2X)" : "🏆 Loyalty & Tiers").tag(0)
                        Text("👑 Partner & Affiliate").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                    if let toast = vm.toastMessage {
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundStyle(LipslayPalette.emerald)
                            Text(toast)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(LipslayPalette.ink)
                            Spacer()
                            Button { vm.toastMessage = nil } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2)
                                    .foregroundStyle(LipslayPalette.mute)
                            }
                        }
                        .padding(12)
                        .background(LipslayPalette.emerald.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .padding(.horizontal, 16)
                    }

                    if let err = vm.errorMessage {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(LipslayPalette.danger)
                            Text(err)
                                .font(.caption)
                                .foregroundStyle(LipslayPalette.danger)
                            Spacer()
                        }
                        .padding(12)
                        .background(LipslayPalette.danger.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .padding(.horizontal, 16)
                    }

                    if selectedTab == 0 {
                        powerPassSection
                    } else {
                        affiliatePartnerSection
                    }
                }
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle(AppConfig.APPLE_SDK_ENABLED ? "Power Pass & Rewards" : "Loyalty & Rewards Hub")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(LipslayPalette.coral)
                }
            }
            .task {
                await vm.loadDashboard()
            }
            .refreshable {
                await vm.loadDashboard(forceRefresh: true)
            }
            .sheet(
                isPresented: Binding(
                    get: { AppConfig.APPLE_SDK_ENABLED && showUniversalCheckout },
                    set: { showUniversalCheckout = $0 }
                )
            ) {
                UniversalCheckoutSheet(
                    title: "\(vm.quantityMultiplier)x Lipslay Power Pass (200% Cap)",
                    subtitle: "Unlocks AED \(Int(vm.totalPoolCapValue)) pool return cap",
                    totalAmount: vm.totalPayAmount,
                    purpose: "power_pass_purchase",
                    allowWalletDirect: true,
                    onSuccess: { completion in
                        Task {
                            if completion.backendPaymentMethod == "wallet" {
                                vm.cashWalletBalance = max(vm.cashWalletBalance, AppEnvironment.shared.wallet.balance)
                                _ = await vm.purchasePowerPass(overrideMethod: "wallet")
                            } else {
                                await vm.verifyStripePassPurchase(
                                    paymentIntentId: completion.paymentIntentId ?? "",
                                    sessionId: completion.sessionId
                                )
                            }
                        }
                    }
                )
            }
            .sheet(isPresented: $showClaimSheet) {
                RewardsClaimPayoutSheet(vm: vm, initialPassId: claimTargetPassId)
            }
            .sheet(isPresented: $showQRModal) {
                ReferralQRCodeSheet(code: vm.affiliateCode, link: vm.referralLink)
            }
            .fullScreenCover(
                item: Binding(
                    get: { AppConfig.APPLE_SDK_ENABLED ? hostedPassWebCheckout : nil },
                    set: { hostedPassWebCheckout = $0 }
                )
            ) { webTarget in
                StripeCheckoutWebViewModal(
                    url: webTarget.url,
                    initialSessionId: webTarget.sessionId,
                    onSuccess: { resolvedSid in
                        hostedPassWebCheckout = nil
                        Task {
                            await vm.verifyStripePassPurchase(
                                paymentIntentId: webTarget.intentId,
                                sessionId: resolvedSid ?? webTarget.sessionId
                            )
                        }
                    },
                    onCancel: {
                        hostedPassWebCheckout = nil
                        vm.errorMessage = "Stripe checkout was cancelled."
                    }
                )
            }
        }
    }

    // MARK: - Tab 0: Universal Power Pass (200% Pool Cap)

    private var powerPassSection: some View {
        VStack(spacing: 18) {
            // Hero Summary Card
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(AppConfig.APPLE_SDK_ENABLED ? "LIPSLAY 2X POWER PASS" : "LIPSLAY LOYALTY & TIER TRACKER")
                        .font(.caption.weight(.heavy))
                        .tracking(1.5)
                        .foregroundStyle(LipslayPalette.luxeGoldChampagne)
                    Spacer()
                    Text(vm.poolShareWeightLabel.uppercased())
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.18))
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                }

                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Claimable Pool & Partner Balance")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.8))
                        Text(String(format: "AED %.2f", vm.availablePartnerBalance))
                            .font(.system(size: 30, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                    }
                    Spacer()
                    Button {
                        showClaimSheet = true
                    } label: {
                        Label("Claim / Withdraw", systemImage: "arrow.up.right.circle.fill")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(Color.white)
                            .foregroundStyle(LipslayPalette.coral)
                            .clipShape(Capsule())
                    }
                }

                Divider().background(Color.white.opacity(0.25))

                HStack {
                    metricPill(label: "Cash Wallet", value: String(format: "AED %.0f", vm.cashWalletBalance))
                    Spacer()
                    metricPill(label: "Pending Escrow", value: String(format: "AED %.0f", vm.pendingEscrowBalance))
                    Spacer()
                    metricPill(label: "Active Passes", value: "\(vm.activePasses.count)")
                }
            }
            .padding(22)
            .background(
                LinearGradient(
                    colors: [Color(hex: 0x2C0B1E), LipslayPalette.coral, Color(hex: 0xB8860B)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(color: LipslayPalette.coral.opacity(0.28), radius: 14, y: 6)
            .padding(.horizontal, 16)

            // Atelier Watch & Earn + Partner Beauty Showcase / Spin Wheel (Guideline 3.1.1-safe complimentary reward)
            CustomerWatchAndEarnCard {
                await vm.loadDashboard(forceRefresh: true)
            }
            .padding(.horizontal, 16)

            // Auto-Compound Card (gated behind `AppConfig.APPLE_SDK_ENABLED`)
            if AppConfig.APPLE_SDK_ENABLED {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                        .font(.title2)
                        .foregroundStyle(LipslayPalette.emerald)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-Compound 2X Passes")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(LipslayPalette.ink)
                        Text("Automatically convert AED 100 pool earnings into a new AED 200 cap pass")
                            .font(.caption2)
                            .foregroundStyle(LipslayPalette.mute)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { vm.autoCompoundEnabled },
                        set: { newValue in Task { await vm.setAutoCompound(newValue) } }
                    ))
                    .labelsHidden()
                    .tint(LipslayPalette.emerald)
                    .disabled(vm.isTogglingAutoCompound)
                }
                .padding(16)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal, 16)
            }

            // Active Pass 200% Progress Bars
            if !vm.activePasses.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Active 2X Pool Passes")
                            .font(.headline)
                            .foregroundStyle(LipslayPalette.ink)
                        Spacer()
                        Text("AED \(Int(vm.activeAccumulatedTotal)) / \(Int(vm.activeCapacityTotal))")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(LipslayPalette.emerald)
                    }
                    .padding(.horizontal, 16)

                    ForEach(vm.activePasses) { pass in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Label(pass.passCode, systemImage: "bolt.shield.fill")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(LipslayPalette.ink)
                                Spacer()
                                Text(String(format: "%.1f%% of 200%% Cap", pass.returnPctOf200))
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(LipslayPalette.coral)
                            }
                            ProgressView(value: pass.progressFraction)
                                .tint(LipslayPalette.emerald)
                            HStack {
                                Text("Earned: AED \(Money.format(pass.accumulatedAmount))")
                                    .font(.caption2)
                                    .foregroundStyle(LipslayPalette.emerald)
                                Spacer()
                                Text("Target Cap: AED \(Money.format(pass.capacityAmount))")
                                    .font(.caption2)
                                    .foregroundStyle(LipslayPalette.mute)
                                if pass.accumulatedAmount > 0 {
                                    Button {
                                        claimTargetPassId = pass.id
                                        showClaimSheet = true
                                    } label: {
                                        Text("Claim Pass")
                                            .font(.system(size: 10.5, weight: .bold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 4)
                                            .background(LipslayPalette.emerald)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(14)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .padding(.horizontal, 16)
                    }
                }
            }

            // Completed / Expired Passes with 1-Tap Re-Buy
            if !vm.passesHistory.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Completed & Expired Passes")
                        .font(.headline)
                        .foregroundStyle(LipslayPalette.ink)
                        .padding(.horizontal, 16)

                    ForEach(vm.passesHistory.prefix(6)) { oldPass in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(oldPass.passCode)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(LipslayPalette.ink)
                                Text("Earned AED \(Money.format(oldPass.accumulatedAmount)) / AED \(Money.format(oldPass.capacityAmount)) • \(oldPass.status.capitalized)")
                                    .font(.caption2)
                                    .foregroundStyle(LipslayPalette.mute)
                            }
                            Spacer()
                            if AppConfig.APPLE_SDK_ENABLED {
                                Button {
                                    let qty = max(1, min(50, Int((oldPass.purchaseAmount / RewardsHubViewModel.unitPassPriceAED).rounded())))
                                    vm.quantityMultiplier = qty
                                    showUniversalCheckout = true
                                } label: {
                                    Label("1-Tap Re-Buy", systemImage: "arrow.clockwise.circle.fill")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(LipslayPalette.coral)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            } else {
                                Text("COMPLETED")
                                    .font(.caption2.weight(.heavy))
                                    .foregroundStyle(LipslayPalette.emerald)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(LipslayPalette.emerald.opacity(0.14))
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(14)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .padding(.horizontal, 16)
                    }
                }
            }

            if AppConfig.APPLE_SDK_ENABLED {
                // 1x / 2x / 5x / 10x Power Pass Selector + Custom Stepper
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Buy Power Pass (AED 100 → AED 200 Cap)")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(LipslayPalette.ink)
                            Text("Each pass earns daily UAE revenue pool shares up to 200%")
                                .font(.caption2)
                                .foregroundStyle(LipslayPalette.mute)
                        }
                        Spacer()
                    }

                    // 1x / 2x / 5x / 10x Pills
                    HStack(spacing: 10) {
                        ForEach(vm.presetMultipliers, id: \.self) { mult in
                            let selected = vm.quantityMultiplier == mult
                            Button {
                                withAnimation(.spring(response: 0.25)) {
                                    vm.quantityMultiplier = mult
                                }
                            } label: {
                                VStack(spacing: 2) {
                                    Text("\(mult)x")
                                        .font(.headline.weight(.heavy))
                                    Text("AED \(mult * 100)")
                                        .font(.system(size: 10, weight: .semibold))
                                }
                                .foregroundStyle(selected ? .white : LipslayPalette.ink)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(selected ? LipslayPalette.coral : LipslayPalette.pageBg)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(selected ? LipslayPalette.coral : LipslayPalette.border, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    // Custom Quantity Stepper
                    HStack {
                        Text("Custom Stack")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LipslayPalette.mute)
                        Spacer()
                        HStack(spacing: 12) {
                            Button {
                                if vm.quantityMultiplier > 1 { vm.quantityMultiplier -= 1 }
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(LipslayPalette.coral)
                            }
                            Text("\(vm.quantityMultiplier)x Passes")
                                .font(.subheadline.weight(.bold).monospacedDigit())
                                .foregroundStyle(LipslayPalette.ink)
                                .frame(minWidth: 84)
                            Button {
                                if vm.quantityMultiplier < 50 { vm.quantityMultiplier += 1 }
                            } label: {
                                Image(systemName: "plus.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(LipslayPalette.coral)
                            }
                        }
                    }

                    // Payment Method Toggle (`LOCK-163`: Lipslay Wallet + Live Stripe Inline Card / PaymentSheet)
                    Picker("Payment Method", selection: $vm.purchasePaymentMethod) {
                        Text("👛 Wallet (AED \(Int(vm.cashWalletBalance)))").tag("wallet")
                        Text("💳 Live Stripe Card").tag("stripe")
                    }
                    .pickerStyle(.segmented)

                    if vm.purchasePaymentMethod == "stripe" {
                        InlineStripeCardFormView(
                            cardState: $inlineCardState,
                            savedCards: AppEnvironment.shared.wallet.savedCards,
                            showSaveCardToggle: true,
                            onOpenPaymentSheetFallback: {
                                Task { await executePassPurchase(forcePaymentSheet: true) }
                            }
                        )
                    }

                    TextField("Partner / Referral Code (optional)", text: $vm.purchaseReferralCode)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.caption)
                        .padding(11)
                        .background(LipslayPalette.pageBg)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    Divider()

                    HStack {
                        Text("You Pay Today")
                            .font(.subheadline)
                            .foregroundStyle(LipslayPalette.mute)
                        Spacer()
                        Text(String(format: "AED %.0f", vm.totalPayAmount))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(LipslayPalette.ink)
                    }
                    HStack {
                        Text("Net Pool Profit Potential (+100%)")
                            .font(.subheadline)
                            .foregroundStyle(LipslayPalette.mute)
                        Spacer()
                        Text(String(format: "+AED %.0f", vm.netProfitCap))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(LipslayPalette.emerald)
                    }
                    HStack {
                        Text("200% Total Return Cap")
                            .font(.headline)
                            .foregroundStyle(LipslayPalette.ink)
                        Spacer()
                        Text(String(format: "AED %.0f", vm.totalPoolCapValue))
                            .font(.title3.weight(.heavy))
                            .foregroundStyle(LipslayPalette.coral)
                    }

                    LipslayPrimaryButton(
                        title: "Activate \(vm.quantityMultiplier)x Pass (AED \(Int(vm.totalPayAmount)))",
                        icon: "bolt.shield.fill",
                        busy: vm.isPurchasing
                    ) {
                        Task { await executePassPurchase(forcePaymentSheet: false) }
                    }
                }
                .padding(18)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(.horizontal, 16)
            } else {
                // Read-Only Earned Reward Tier Tracker & Physical Service Promo Vouchers (`!AppConfig.APPLE_SDK_ENABLED`)
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Earned Reward Tier Tracker", systemImage: "crown.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(LipslayPalette.ink)
                        Spacer()
                        Text(vm.currentTierName)
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(LipslayPalette.emerald)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(LipslayPalette.emerald.opacity(0.14))
                            .clipShape(Capsule())
                    }

                    Text("Track your active loyalty tier, completed booking quests, and physical salon service promo vouchers earned through UAE bookings and referrals.")
                        .font(.caption)
                        .foregroundStyle(LipslayPalette.mute)

                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Promo Vouchers")
                                .font(.caption2)
                                .foregroundStyle(LipslayPalette.mute)
                            Text("AED \(Money.format(vm.promoWalletBalance))")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(LipslayPalette.coral)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(LipslayPalette.pageBg)
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                        VStack(alignment: .leading, spacing: 3) {
                            Text("Booking Quests")
                                .font(.caption2)
                                .foregroundStyle(LipslayPalette.mute)
                            Text("\(vm.quests.filter(\.completed).count) / \(vm.quests.count) Completed")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(LipslayPalette.emerald)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(LipslayPalette.pageBg)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    Button {
                        withAnimation { selectedTab = 1 }
                    } label: {
                        HStack {
                            Image(systemName: "gift.fill")
                            Text("View Quests, Referrals & Promo Vouchers")
                                .font(.subheadline.weight(.bold))
                            Spacer()
                            Image(systemName: "chevron.right")
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(LipslayPalette.coral)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
                .padding(18)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(.horizontal, 16)
            }

            // Recharge History Card
            if !vm.rechargeHistory.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Wallet & Power Pass Recharge History", systemImage: "clock.arrow.circlepath")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(LipslayPalette.ink)
                        Spacer()
                        Text("\(vm.rechargeHistory.count) Entries")
                            .font(.caption2)
                            .foregroundStyle(LipslayPalette.mute)
                    }
                    ForEach(vm.rechargeHistory.prefix(5)) { rec in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rec.title)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(LipslayPalette.ink)
                                Text(rec.date)
                                    .font(.caption2)
                                    .foregroundStyle(LipslayPalette.mute)
                            }
                            Spacer()
                            Text("+AED \(Money.format(rec.amount))")
                                .font(.caption.weight(.heavy))
                                .foregroundStyle(LipslayPalette.emerald)
                        }
                        Divider()
                    }
                }
                .padding(16)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal, 16)
            }

            // Power Pass T&Cs Accordion
            DisclosureGroup(isExpanded: $showTermsExpanded) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("• Each AED 100 Power Pass participates in Lipslay UAE's daily completed-service & Mall sales reward pool until reaching its 200% commercial reward cap (AED 200).")
                    Text("• Daily reward shares are variable based on actual UAE platform booking volume — this is a commercial loyalty & revenue-sharing reward program, not a fixed-interest deposit.")
                    Text("• Pool rewards can be converted to spendable Lipslay Wallet Credit at any amount, rolled into fresh 2X passes via Auto-Compound, or withdrawn via UAE IBAN once claimable pass balance reaches AED 100.00+.")
                }
                .font(.caption)
                .foregroundStyle(LipslayPalette.mute)
                .padding(.top, 8)
            } label: {
                Label("Power Pass Terms, Pool Rules & Eligibility", systemImage: "doc.text.magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(LipslayPalette.ink)
            }
            .padding(16)
            .background(LipslayPalette.surface2)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 16)
        }
    }

    private func executePassPurchase(forcePaymentSheet: Bool) async {
        vm.errorMessage = nil
        var pmIdToUse: String? = nil

        if vm.purchasePaymentMethod == "stripe" && !forcePaymentSheet && !inlineCardState.isBlank {
            if let validationErr = inlineCardState.validationError {
                vm.errorMessage = validationErr
                return
            }
            if let savedPm = inlineCardState.selectedSavedCardId, !savedPm.isEmpty {
                pmIdToUse = savedPm
            } else if let exp = inlineCardState.parsedExpiry {
                vm.isPurchasing = true
                do {
                    pmIdToUse = try await StripeService.shared.createCardPaymentMethod(
                        number: inlineCardState.rawDigits,
                        expMonth: exp.month,
                        expYear: exp.year,
                        cvc: inlineCardState.cvc,
                        cardholderName: inlineCardState.cardholderName,
                        publishableKey: vm.stripePublishableKey
                    )
                } catch {
                    vm.isPurchasing = false
                    vm.errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
                    return
                }
                vm.isPurchasing = false
            }
        }

        let outcome = await vm.purchasePowerPass(
            overrideMethod: pmIdToUse != nil ? "card_direct" : vm.purchasePaymentMethod,
            paymentMethodId: pmIdToUse
        )
        switch outcome {
        case .needsWalletShortfallCheckout:
            showUniversalCheckout = true
        case .needsHostedWebCheckout(let url, let sessionId, let intentId):
            hostedPassWebCheckout = RewardsHostedSession(
                url: url,
                sessionId: sessionId,
                intentId: intentId
            )
        case .completed, .failed:
            break
        }
    }

    private func metricPill(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.75))
            Text(value)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
        }
    }

    // MARK: - Tab 1: Universal Affiliate & 4-Tier Influencer Hub

    private var affiliatePartnerSection: some View {
        VStack(spacing: 18) {
            // Referral & QR Hero Card
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    let formattedJoinReward = RewardsHubViewModel.formatRewardAED(vm.perJoinRewardAed)
                    Text("GIVE \(formattedJoinReward), GET \(formattedJoinReward)")
                        .font(.caption.weight(.heavy))
                        .tracking(1.3)
                        .foregroundStyle(LipslayPalette.luxeGoldChampagne)
                    Spacer()
                    Text("\(vm.currentCommissionRate)% COMMISSION")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.2))
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                }

                Text("Invite Friends & Earn Lifetime Beauty Cash")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)

                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Total Earned")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.75))
                        Text("AED \(Money.format(vm.totalCommissionEarned))")
                            .font(.headline.weight(.heavy))
                            .foregroundStyle(LipslayPalette.luxeGoldChampagne)
                    }
                    Divider().frame(height: 28).background(Color.white.opacity(0.25))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Joined")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.75))
                        Text("\(vm.joinedCount) Friends")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                    }
                    Divider().frame(height: 28).background(Color.white.opacity(0.25))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pending")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.75))
                        Text("\(vm.pendingInvitedCount)")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                    }
                }

                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("YOUR PARTNER CODE")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white.opacity(0.7))
                        Text(vm.affiliateCode)
                            .font(.headline.monospaced())
                            .foregroundStyle(LipslayPalette.luxeGoldChampagne)
                    }
                    Spacer()
                    Button {
                        UIPasteboard.general.string = vm.affiliateCode
                        vm.toastMessage = "Copied code \(vm.affiliateCode)!"
                    } label: {
                        Image(systemName: "doc.on.doc.fill")
                            .font(.caption.weight(.bold))
                            .padding(9)
                            .background(Color.white.opacity(0.2))
                            .foregroundStyle(.white)
                            .clipShape(Circle())
                    }

                    Button {
                        showQRModal = true
                    } label: {
                        Image(systemName: "qrcode")
                            .font(.caption.weight(.bold))
                            .padding(9)
                            .background(Color.white.opacity(0.2))
                            .foregroundStyle(.white)
                            .clipShape(Circle())
                    }

                    ShareLink(
                        item: "Book luxury home salon services on Lipslay UAE with my code \(vm.affiliateCode) and get \(RewardsHubViewModel.formatRewardAED(vm.perJoinRewardAed)) FREE! \(vm.referralLink)"
                    ) {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.white)
                            .foregroundStyle(LipslayPalette.coral)
                            .clipShape(Capsule())
                    }
                }
                .padding(12)
                .background(Color.black.opacity(0.22))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .padding(20)
            .background(
                LinearGradient(
                    colors: [LipslayPalette.coral, Color(hex: 0x4A0E2E)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(.horizontal, 16)

            // Partner Quests
            VStack(alignment: .leading, spacing: 10) {
                Text("Partner Quests & Milestones")
                    .font(.headline)
                    .foregroundStyle(LipslayPalette.ink)
                    .padding(.horizontal, 16)

                ForEach(vm.quests) { quest in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: quest.completed ? "checkmark.seal.fill" : "bolt.circle.fill")
                                .foregroundStyle(quest.completed ? LipslayPalette.emerald : LipslayPalette.coral)
                            Text(quest.title)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(LipslayPalette.ink)
                            Spacer()
                            Text(quest.rewardLabel)
                                .font(.caption2.weight(.heavy))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(LipslayPalette.emerald.opacity(0.14))
                                .foregroundStyle(LipslayPalette.emerald)
                                .clipShape(Capsule())
                        }
                        Text(quest.subtitle)
                            .font(.caption)
                            .foregroundStyle(LipslayPalette.mute)
                        ProgressView(value: Double(min(quest.progress, quest.target)), total: Double(max(1, quest.target)))
                            .tint(quest.completed ? LipslayPalette.emerald : LipslayPalette.coral)
                    }
                    .padding(14)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 16)
                }
            }

            // 4-Tier Influencer Progression Ladder
            VStack(alignment: .leading, spacing: 12) {
                Text("4-Tier Influencer & Affiliate Ladder")
                    .font(.headline)
                    .foregroundStyle(LipslayPalette.ink)
                    .padding(.horizontal, 16)

                ForEach(vm.influencerTiers, id: \.name) { tier in
                    let isCurrent = vm.currentTierName == tier.name
                    HStack(spacing: 12) {
                        Image(systemName: isCurrent ? "crown.fill" : "star.circle.fill")
                            .font(.title2)
                            .foregroundStyle(isCurrent ? LipslayPalette.luxeGold : LipslayPalette.coral.opacity(0.6))

                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(tier.name)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(LipslayPalette.ink)
                                if isCurrent {
                                    Text("CURRENT TIER")
                                        .font(.system(size: 9, weight: .heavy))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(LipslayPalette.luxeGold.opacity(0.2))
                                        .foregroundStyle(LipslayPalette.luxeGold)
                                        .clipShape(Capsule())
                                }
                                Spacer()
                                Text(tier.range)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(LipslayPalette.mute)
                            }
                            Text(tier.perk)
                                .font(.caption)
                                .foregroundStyle(LipslayPalette.mute)
                        }
                    }
                    .padding(14)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(isCurrent ? LipslayPalette.luxeGold : Color.clear, lineWidth: 1.5)
                    )
                    .padding(.horizontal, 16)
                }
            }

            // Custom Vanity Code Studio
            VStack(alignment: .leading, spacing: 10) {
                Label("Claim Your Custom Vanity Code", systemImage: "sparkles")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(LipslayPalette.ink)
                Text("Personalize your referral code for Instagram / TikTok followers (e.g., LIPS-SARA).")
                    .font(.caption)
                    .foregroundStyle(LipslayPalette.mute)

                if !vm.vanityCodes.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(vm.vanityCodes, id: \.self) { code in
                                Button {
                                    UIPasteboard.general.string = code
                                    vm.toastMessage = "Copied \(code)!"
                                } label: {
                                    Label(code, systemImage: "doc.on.doc")
                                        .font(.caption.weight(.bold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(LipslayPalette.coral.opacity(0.12))
                                        .foregroundStyle(LipslayPalette.coral)
                                        .clipShape(Capsule())
                                }
                            }
                        }
                    }
                }

                HStack(spacing: 10) {
                    TextField("e.g. LIPS-SARA", text: $vm.customVanityCode)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .padding(12)
                        .background(LipslayPalette.pageBg)
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                    Button {
                        Task { await vm.claimVanityCode() }
                    } label: {
                        if vm.isSavingVanity {
                            ProgressView().tint(.white)
                                .padding(.horizontal, 14)
                        } else {
                            Text("Claim")
                                .font(.subheadline.weight(.bold))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .background(LipslayPalette.coral)
                                .foregroundStyle(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    .disabled(vm.isSavingVanity)
                }
            }
            .padding(16)
            .background(LipslayPalette.surface2)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 16)

            // Social Auto-Post Bonus Studio
            VStack(alignment: .leading, spacing: 10) {
                Label("Social Auto-Post Studio (+AED 25 Bonus)", systemImage: "video.badge.plus")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(LipslayPalette.ink)
                Text("Tag @LipslayUAE on Instagram, TikTok, or Snapchat and paste your link below to earn AED 25 instant credit.")
                    .font(.caption)
                    .foregroundStyle(LipslayPalette.mute)

                Picker("Platform", selection: $vm.selectedPlatform) {
                    Text("Instagram").tag("Instagram")
                    Text("TikTok").tag("TikTok")
                    Text("Snapchat").tag("Snapchat")
                }
                .pickerStyle(.segmented)

                HStack(spacing: 10) {
                    TextField("Paste Reel / Story link...", text: $vm.socialPostUrl)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(12)
                        .background(LipslayPalette.pageBg)
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                    Button {
                        Task { await vm.submitSocialPost() }
                    } label: {
                        if vm.isSubmittingSocial {
                            ProgressView().tint(.white)
                                .padding(.horizontal, 14)
                        } else {
                            Text("Submit")
                                .font(.subheadline.weight(.bold))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .background(LipslayPalette.coral)
                                .foregroundStyle(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    .disabled(vm.isSubmittingSocial)
                }
            }
            .padding(16)
            .background(LipslayPalette.surface2)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 16)

            // Commission, Sales Pool & Claim Ledgers
            VStack(alignment: .leading, spacing: 12) {
                Text("Earnings, Pool & Payout Ledgers")
                    .font(.headline)
                    .foregroundStyle(LipslayPalette.ink)

                Picker("Ledger", selection: $ledgerSegment) {
                    Text("Commissions").tag(0)
                    Text("Sales Pool").tag(1)
                    Text("Claims").tag(2)
                    Text("Recharges").tag(3)
                }
                .pickerStyle(.segmented)

                let activeRows: [RewardsLedgerRowItem] = {
                    switch ledgerSegment {
                    case 0:
                        return vm.commissionLedger.isEmpty ? vm.inviteHistory : vm.commissionLedger
                    case 1:
                        return vm.salesPoolBreakdown
                    case 2:
                        return vm.claimHistory
                    default:
                        return vm.rechargeHistory
                    }
                }()

                if activeRows.isEmpty {
                    Text("No entries recorded in this ledger yet.")
                        .font(.caption)
                        .foregroundStyle(LipslayPalette.mute)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 18)
                } else {
                    ForEach(activeRows.prefix(15)) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(LipslayPalette.ink)
                                Text(item.subtitle.isEmpty ? item.date : "\(item.subtitle) • \(item.date)")
                                    .font(.caption2)
                                    .foregroundStyle(LipslayPalette.mute)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("AED \(Money.format(item.amount))")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(LipslayPalette.emerald)
                                Text(item.status.uppercased())
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(LipslayPalette.mute)
                            }
                        }
                        .padding(.vertical, 6)
                        Divider()
                    }
                }
            }
            .padding(16)
            .background(LipslayPalette.surface2)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(.horizontal, 16)
        }
    }
}

private struct RewardsHostedSession: Identifiable {
    let id = UUID()
    let url: URL
    let sessionId: String?
    let intentId: String
}

// MARK: - Claim Payout Modal (`wallet_credit`, `cash_withdrawal`, `auto_renew`)

private struct RewardsClaimPayoutSheet: View {
    @ObservedObject var vm: RewardsHubViewModel
    var initialPassId: String = ""
    @Environment(\.dismiss) private var dismiss

    @State private var method: String = "wallet_credit"
    @State private var selectedPassId: String = ""
    @State private var amountText: String = ""
    @State private var bankName: String = ""
    @State private var accountHolder: String = ""
    @State private var iban: String = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Available to Claim")
                            .font(.caption)
                            .foregroundStyle(LipslayPalette.mute)
                        Text(String(format: "AED %.2f", vm.availablePartnerBalance))
                            .font(.system(size: 28, weight: .heavy, design: .rounded))
                            .foregroundStyle(LipslayPalette.emerald)
                    }

                    if !vm.activePasses.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Target Power Pass")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(LipslayPalette.mute)
                            Picker("Power Pass", selection: $selectedPassId) {
                                Text("All Partner & Pool Balance").tag("")
                                ForEach(vm.activePasses) { pass in
                                    Text("\(pass.passCode) (AED \(Money.format(pass.accumulatedAmount)))").tag(pass.id)
                                }
                            }
                            .pickerStyle(.menu)
                        }
                    }

                    Picker("Payout Destination", selection: $method) {
                        Text("Wallet Credit").tag("wallet_credit")
                        Text("IBAN Payout").tag("cash_withdrawal")
                        if AppConfig.APPLE_SDK_ENABLED {
                            Text("2X Re-Invest").tag("auto_renew")
                        }
                    }
                    .pickerStyle(.segmented)

                    TextField("Amount in AED", text: $amountText)
                        .keyboardType(.decimalPad)
                        .padding(13)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    if method == "cash_withdrawal" {
                        Text("Minimum IBAN cash withdrawal is AED 100.00.")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(LipslayPalette.amber)
                        TextField("UAE Bank Name (e.g. Emirates NBD, ADCB)", text: $bankName)
                            .padding(13)
                            .background(LipslayPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        TextField("Account Holder Full Name", text: $accountHolder)
                            .padding(13)
                            .background(LipslayPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        TextField("UAE IBAN (AE...)", text: $iban)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .padding(13)
                            .background(LipslayPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    } else if method == "auto_renew" {
                        Text("Rolls your partner balance directly into new 200%-cap Power Passes with zero withdrawal fee.")
                            .font(.caption)
                            .foregroundStyle(LipslayPalette.mute)
                    } else {
                        Text("Credits your spendable Lipslay Wallet immediately for any UAE booking or Mall order.")
                            .font(.caption)
                            .foregroundStyle(LipslayPalette.mute)
                    }

                    if let err = vm.errorMessage {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(LipslayPalette.danger)
                    }

                    LipslayPrimaryButton(
                        title: "Submit Claim",
                        icon: "checkmark.seal.fill",
                        busy: vm.isSubmittingClaim
                    ) {
                        let amt = Double(amountText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? vm.availablePartnerBalance
                        Task {
                            if await vm.submitClaim(
                                method: method,
                                amount: amt,
                                powerPassId: selectedPassId.isEmpty ? nil : selectedPassId,
                                bankName: bankName,
                                accountHolder: accountHolder,
                                iban: iban
                            ) {
                                dismiss()
                            }
                        }
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Claim Rewards")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .onAppear {
                selectedPassId = initialPassId
                if let targetPass = vm.activePasses.first(where: { $0.id == initialPassId }), targetPass.accumulatedAmount > 0 {
                    amountText = String(format: "%.2f", targetPass.accumulatedAmount)
                } else if vm.availablePartnerBalance > 0 {
                    amountText = String(format: "%.2f", vm.availablePartnerBalance)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - CoreImage Referral QR Code Modal (`CIQRCodeGenerator`)

private struct ReferralQRCodeSheet: View {
    let code: String
    let link: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Text("Scan to Join Lipslay UAE")
                    .font(.headlineSmall)
                    .foregroundStyle(LipslayPalette.ink)

                if let qrImage = Self.makeQRCode(from: link) {
                    Image(uiImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 220, height: 220)
                        .padding(18)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
                }

                Text(code)
                    .font(.title2.weight(.heavy).monospaced())
                    .foregroundStyle(LipslayPalette.coral)

                Text(link)
                    .font(.caption)
                    .foregroundStyle(LipslayPalette.mute)
                    .multilineTextAlignment(.center)

                ShareLink(item: link) {
                    Label("Share Partner Link", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(LipslayPalette.coral)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .padding(.top, 4)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Partner QR Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private static func makeQRCode(from string: String) -> UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
