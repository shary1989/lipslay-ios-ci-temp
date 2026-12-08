import SwiftUI
import Foundation
import UIKit

// MARK: - Subscription & Billing Hub + Badge Store + VIP Loyalty + CRM Pro Paywall (`LOCK-163` Wallet + Live Stripe Card + WKWebView)

struct SubscriptionPlanCatalogItem: Identifiable {
    let id: String
    let slug: String
    let title: String
    let subtitle: String
    let priceAed: Double
    let billingPeriod: String
    let badgeColorHex: UInt32
    let iconName: String
    let freeUnlockBookingsThreshold: Int
    var isCurrent: Bool
    let features: [String]
}

struct SubscriptionHostedWebTarget: Identifiable {
    let id = UUID()
    let slug: String
    let title: String
    let url: URL
    let sessionId: String?
    let subscriptionId: String
}

@MainActor
enum SubscriptionCheckoutHelper {
    enum PlanActivationResult {
        case activated(message: String)
        case needsHostedWebCheckout(SubscriptionHostedWebTarget)
    }

    /// Finalizes `/subscription/checkout` + `/subscription/confirm` after `UniversalCheckoutSheet`
    /// or direct Wallet / Stripe payment.
    static func finalizePlanAfterCheckout(
        plan: SubscriptionPlanCatalogItem,
        completion: UniversalCheckoutCompletion
    ) async throws -> PlanActivationResult {
        let api = AppEnvironment.shared.api
        let method = completion.backendPaymentMethod // "wallet" or "stripe"

        var body: [String: Any] = [
            "plan_slug": plan.slug,
            "payment_method": method
        ]
        if let pi = completion.paymentIntentId, !pi.isEmpty {
            body["payment_intent_id"] = pi
        }
        if let sid = completion.sessionId, !sid.isEmpty {
            body["session_id"] = sid
        }
        if let pm = completion.paymentMethodId, !pm.isEmpty {
            body["payment_method_id"] = pm
        }

        let res = try await api.post("/subscription/checkout", body)
        let data = res.json("data").object != nil ? res.json("data") : res

        if data.bool("free_unlocked")
            || data.bool("paid_via_wallet")
            || data.string("status").lowercased() == "active"
            || res.bool("free_unlocked")
            || res.bool("paid_via_wallet")
            || res.string("status").lowercased() == "active" {
            await AppEnvironment.shared.wallet.fetchBalance()
            return .activated(message: res.string("message", default: "\(plan.title) activated successfully!"))
        }

        // If `UniversalCheckoutSheet` already charged the card via `/account/wallet/topup`,
        // retry `/subscription/checkout` with `"wallet"` or confirm directly.
        if method == "stripe", let pi = completion.paymentIntentId, !pi.isEmpty {
            if let walletRetry = try? await api.post("/subscription/checkout", [
                "plan_slug": plan.slug,
                "payment_method": "wallet",
                "payment_intent_id": pi
            ]), (walletRetry.bool("paid_via_wallet") || walletRetry.string("status").lowercased() == "active") {
                await AppEnvironment.shared.wallet.fetchBalance()
                return .activated(message: walletRetry.string("message", default: "\(plan.title) activated!"))
            }

            if let confirmRes = try? await api.post("/subscription/confirm", [
                "payment_intent_id": pi,
                "session_id": completion.sessionId ?? "",
                "plan_slug": plan.slug
            ]) {
                await AppEnvironment.shared.wallet.fetchBalance()
                return .activated(message: confirmRes.string("message", default: "\(plan.title) activated!"))
            }
        }

        let checkoutUrlStr = !data.string("checkout_url").isEmpty ? data.string("checkout_url") : res.string("checkout_url")
        if let url = URL(string: checkoutUrlStr), checkoutUrlStr.lowercased().hasPrefix("http") {
            let sid = data.string("session_id", default: res.string("session_id"))
            let subId = data.string("subscription_id", default: res.string("subscription_id"))
            return .needsHostedWebCheckout(
                SubscriptionHostedWebTarget(
                    slug: plan.slug,
                    title: plan.title,
                    url: url,
                    sessionId: sid.isEmpty ? nil : sid,
                    subscriptionId: subId
                )
            )
        }

        return .activated(message: res.string("message", default: "\(plan.title) activated!"))
    }

    static func confirmHostedWebSubscription(target: SubscriptionHostedWebTarget, resolvedSessionId: String?) async throws -> String {
        let api = AppEnvironment.shared.api
        var body: [String: Any] = ["plan_slug": target.slug]
        if let sid = resolvedSessionId ?? target.sessionId, !sid.isEmpty {
            body["session_id"] = sid
        }
        if !target.subscriptionId.isEmpty {
            body["subscription_id"] = target.subscriptionId
        }
        _ = try? await api.post("/v1/universal/rewards/stripe-verify", body)
        let res = try await api.post("/subscription/confirm", body)
        await AppEnvironment.shared.wallet.fetchBalance()
        return res.string("message", default: "\(target.title) activated!")
    }

    static func claimFreeMilestoneUnlock(plan: SubscriptionPlanCatalogItem) async throws -> String {
        let api = AppEnvironment.shared.api
        let payload: [String: Any] = [
            "plan_slug": plan.slug,
            "payment_method": "free_milestone",
            "free_unlock": true
        ]
        if let res = try? await api.post("/subscription/claim-free-unlock", payload) {
            return res.string("message", default: "\(plan.title) unlocked via completed bookings milestone!")
        }
        let res = try await api.post("/subscription/checkout", payload)
        return res.string("message", default: "\(plan.title) unlocked via completed bookings milestone!")
    }

    static func defaultBadgePlans() -> [SubscriptionPlanCatalogItem] {
        [
            SubscriptionPlanCatalogItem(id: "vip_customer", slug: "vip_customer", title: "Lipslay VIP Sanctuary", subtitle: "Gold VIP Crown & Zero Peak Fees", priceAed: 35, billingPeriod: "monthly", badgeColorHex: 0xD4AF37, iconName: "crown.fill", freeUnlockBookingsThreshold: 0, isCurrent: false, features: ["Gold VIP Crown on Profile & Chat", "4K Video & 60-Min Voice Notes", "Priority Female Specialist Dispatch", "Zero Peak-Hour Surcharges"]),
            SubscriptionPlanCatalogItem(id: "crm_pro", slug: "crm_pro", title: "Messenger CRM Pro", subtitle: "Lead Tags, Stages & Priority Inbox", priceAed: 19, billingPeriod: "monthly", badgeColorHex: 0x2563EB, iconName: "tray.full.fill", freeUnlockBookingsThreshold: 0, isCurrent: false, features: ["Unlimited Custom Lead Tags & Stages", "Priority Pinned Client Threads", "Instant Unread & Stage Filter Strip"]),
            SubscriptionPlanCatalogItem(id: "beauty_expert", slug: "beauty_expert", title: "Verified Beauty Expert Badge", subtitle: "Top Search Boost & Verified Seal", priceAed: 49, billingPeriod: "monthly", badgeColorHex: 0xE11D48, iconName: "sparkles", freeUnlockBookingsThreshold: 12, isCurrent: false, features: ["Verified Salon Artist Seal", "Free Automatic Unlock at 12 Monthly Bookings", "Priority Reels Discovery Placement"]),
            SubscriptionPlanCatalogItem(id: "bridal_artist", slug: "bridal_artist", title: "Master Bridal & Makeup Badge", subtitle: "Luxury Bridal Portfolio Seal", priceAed: 99, billingPeriod: "monthly", badgeColorHex: 0xDB2777, iconName: "wand.and.stars", freeUnlockBookingsThreshold: 15, isCurrent: false, features: ["Verified Bridal Stylist Crown", "Free Unlock at 15 Monthly Bridal Bookings", "Featured Placement in All 7 UAE Emirates"]),
            SubscriptionPlanCatalogItem(id: "spa_therapist", slug: "spa_therapist", title: "Certified Wellness & Spa Therapist", subtitle: "Hammam, Thai & Moroccan Bath Seal", priceAed: 59, billingPeriod: "monthly", badgeColorHex: 0x059669, iconName: "leaf.fill", freeUnlockBookingsThreshold: 14, isCurrent: false, features: ["Verified Home Spa Specialist Seal", "Free Unlock at 14 Monthly Bookings", "Direct Combo Package Priority"]),
            SubscriptionPlanCatalogItem(id: "nail_lash_pro", slug: "nail_lash_pro", title: "24-Shade Nail & Lash Studio Pro", subtitle: "Gel, BIAB & Russian Lash Seal", priceAed: 45, billingPeriod: "monthly", badgeColorHex: 0xD97706, iconName: "hand.raised.fingers.spread.fill", freeUnlockBookingsThreshold: 12, isCurrent: false, features: ["24-Shade Swatch Studio Badge", "Free Unlock at 12 Monthly Appointments", "Lookbook Carousel Boost"]),
            SubscriptionPlanCatalogItem(id: "creator_studio", slug: "creator_studio", title: "Verified Reels Creator Badge", subtitle: "HD Studio & Gift Monetization", priceAed: 39, billingPeriod: "monthly", badgeColorHex: 0x7C3AED, iconName: "play.rectangle.fill", freeUnlockBookingsThreshold: 10, isCurrent: false, features: ["Verified Creator Checkmark on Reels", "Direct Service Link & Book Now CTA", "Instant Coin-to-Wallet Gift Exchange"]),
            SubscriptionPlanCatalogItem(id: "retail_shop", slug: "retail_shop", title: "Verified Boutique & Mall Seller", subtitle: "Official Lipslay Mall Storefront", priceAed: 79, billingPeriod: "monthly", badgeColorHex: 0xDB2777, iconName: "bag.fill", freeUnlockBookingsThreshold: 20, isCurrent: false, features: ["Official Boutique Verification", "Multi-Vendor Cart Integration", "Featured Product Carousel Boost"]),
            SubscriptionPlanCatalogItem(id: "b2b_agency", slug: "b2b_agency", title: "Enterprise Salon / B2B Agency", subtitle: "Multi-Staff & Agency Fleet Badge", priceAed: 149, billingPeriod: "monthly", badgeColorHex: 0x0F172A, iconName: "building.2.fill", freeUnlockBookingsThreshold: 30, isCurrent: false, features: ["Enterprise Partner Verification", "Multi-Specialist Dispatch Priority", "Wholesale B2B Supply Discounts"])
        ]
    }
}

// MARK: - 1. Subscription & Billing Hub (`SubscriptionScreen.kt`)

struct SubscriptionHubView: View {
    @ObservedObject private var walletVm = AppEnvironment.shared.wallet
    @State private var isActive = false
    @State private var activeBadge: String = ""
    @State private var renewalDate: String = ""
    @State private var completedBookingsCount: Int = 0
    @State private var plans: [SubscriptionPlanCatalogItem] = SubscriptionCheckoutHelper.defaultBadgePlans()
    @State private var checkoutTargetPlan: SubscriptionPlanCatalogItem?
    @State private var hostedWebTarget: SubscriptionHostedWebTarget?
    @State private var busySlug: String?
    @State private var statusBanner: String?
    @State private var errorBanner: String?
    @State private var showBadgeStore = false
    @State private var showCrmPaywall = false

    private let api = AppEnvironment.shared.api

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: isActive ? "checkmark.seal.fill" : "crown.fill")
                            .font(.title2)
                            .foregroundStyle(LipslayPalette.luxeGoldChampagne)
                        Text(isActive ? "ACTIVE MEMBERSHIP" : "LIPSLAY MEMBERSHIPS & BADGES")
                            .font(.labelLarge)
                            .foregroundStyle(LipslayPalette.luxeGoldChampagne)
                        Spacer()
                        if !activeBadge.isEmpty {
                            Text(activeBadge.uppercased())
                                .font(.caption2.weight(.heavy))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(LipslayPalette.luxeGoldChampagne)
                                .clipShape(Capsule())
                        }
                    }

                    Text(isActive ? "Your premium Lipslay perks are unlocked." : "Track your completed salon booking milestones, VIP status & verified badges.")
                        .font(.titleMedium)
                        .foregroundStyle(.white)

                    if !renewalDate.isEmpty {
                        Text("Renews / Valid until: \(renewalDate)")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.8))
                    }

                    HStack {
                        if AppConfig.APPLE_SDK_ENABLED {
                            Label("👛 Lipslay Wallet: AED \(String(format: "%.2f", walletVm.balance))", systemImage: "wallet.pass.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                            Spacer()
                            Text("Wallet + Live Stripe 3DS")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(LipslayPalette.luxeGoldChampagne)
                        } else {
                            Label("Completed Salon Bookings: \(completedBookingsCount)", systemImage: "checkmark.seal.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                            Spacer()
                            Text("Milestone Status")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(LipslayPalette.luxeGoldChampagne)
                        }
                    }
                    .padding(.top, 4)
                }
                .padding(20)
                .background(LipslayGradients.luxeDarkBackdrop)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))

                if let msg = statusBanner {
                    Text(msg)
                        .font(.bodySmall.weight(.semibold))
                        .foregroundStyle(LipslayPalette.emerald)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LipslayPalette.emerald.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                }

                if let err = errorBanner {
                    Text(err)
                        .font(.bodySmall)
                        .foregroundStyle(LipslayPalette.danger)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LipslayPalette.danger.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                }

                HStack(spacing: 10) {
                    Button {
                        showBadgeStore = true
                    } label: {
                        Label("9 Verified Badges", systemImage: "rosette")
                            .font(.labelLarge)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(LipslayGradients.coralCta)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        showCrmPaywall = true
                    } label: {
                        Label(AppConfig.APPLE_SDK_ENABLED ? "CRM Pro (AED 19)" : "CRM Pro Perks", systemImage: "tray.full.fill")
                            .font(.labelLarge)
                            .foregroundStyle(LipslayPalette.navBlue)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(LipslayPalette.navBlue.opacity(0.12))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                ForEach(plans.prefix(5)) { plan in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: plan.iconName)
                                .font(.title3)
                                .foregroundStyle(Color(hex: plan.badgeColorHex))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(plan.title)
                                    .font(.titleSmall)
                                    .foregroundStyle(LipslayPalette.ink)
                                Text(plan.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(LipslayPalette.mute)
                            }
                            Spacer()
                            if AppConfig.APPLE_SDK_ENABLED {
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text("AED \(Int(plan.priceAed))")
                                        .font(.titleMedium)
                                        .foregroundStyle(LipslayPalette.coral)
                                    Text("/ \(plan.billingPeriod)")
                                        .font(.caption2)
                                        .foregroundStyle(LipslayPalette.mute)
                                }
                            } else {
                                Text(plan.isCurrent ? "ACTIVE" : "TIER PERK")
                                    .font(.caption2.weight(.heavy))
                                    .foregroundStyle(plan.isCurrent ? .white : LipslayPalette.emerald)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(plan.isCurrent ? LipslayPalette.emerald : LipslayPalette.emerald.opacity(0.14))
                                    .clipShape(Capsule())
                            }
                        }

                        ForEach(plan.features, id: \.self) { feat in
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(LipslayPalette.emerald)
                                Text(feat)
                                    .font(.caption)
                                    .foregroundStyle(LipslayPalette.body)
                            }
                        }

                        if AppConfig.APPLE_SDK_ENABLED {
                            LipslayPrimaryButton(
                                title: plan.isCurrent ? "Current Active Plan" : "Activate \(plan.title) (Wallet / Card)",
                                icon: plan.isCurrent ? "checkmark.seal.fill" : "bolt.fill",
                                enabled: !plan.isCurrent && busySlug == nil,
                                busy: busySlug == plan.slug
                            ) {
                                errorBanner = nil
                                statusBanner = nil
                                checkoutTargetPlan = plan
                            }
                        } else {
                            if plan.freeUnlockBookingsThreshold > 0 {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text("Free Unlock via Completed Salon Bookings")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(LipslayPalette.ink)
                                        Spacer()
                                        Text("\(min(completedBookingsCount, plan.freeUnlockBookingsThreshold)) / \(plan.freeUnlockBookingsThreshold)")
                                            .font(.caption2.weight(.heavy))
                                            .foregroundStyle(LipslayPalette.emerald)
                                    }
                                    ProgressView(
                                        value: Double(min(completedBookingsCount, plan.freeUnlockBookingsThreshold)),
                                        total: Double(max(1, plan.freeUnlockBookingsThreshold))
                                    )
                                    .tint(LipslayPalette.emerald)
                                }
                            }

                            if !plan.isCurrent && plan.freeUnlockBookingsThreshold > 0 && completedBookingsCount >= plan.freeUnlockBookingsThreshold {
                                LipslayPrimaryButton(
                                    title: "Claim Free Milestone Unlock",
                                    icon: "gift.fill",
                                    enabled: busySlug == nil,
                                    busy: busySlug == plan.slug
                                ) {
                                    Task { await claimMilestoneUnlock(plan) }
                                }
                            } else {
                                HStack(spacing: 8) {
                                    Image(systemName: plan.isCurrent ? "checkmark.seal.fill" : "rosette")
                                        .foregroundStyle(LipslayPalette.emerald)
                                    Text(plan.isCurrent ? "Active on Your Account" : "Earned via Completed Bookings / Active Account Status")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(LipslayPalette.emerald)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(LipslayPalette.emerald.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                            }
                        }
                    }
                    .padding(16)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                }

                if AppConfig.APPLE_SDK_ENABLED && isActive {
                    Button {
                        Task { await cancelSubscription() }
                    } label: {
                        Text("Cancel Auto-Renewal")
                            .font(.labelLarge)
                            .foregroundStyle(LipslayPalette.danger)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                    }
                }
            }
            .padding(16)
        }
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .navigationTitle("Subscriptions & Billing")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showBadgeStore) {
            BadgeStoreSheetView()
        }
        .sheet(isPresented: $showCrmPaywall) {
            CrmUpgradePaywallSheetView()
        }
        .sheet(
            item: Binding(
                get: { AppConfig.APPLE_SDK_ENABLED ? checkoutTargetPlan : nil },
                set: { checkoutTargetPlan = $0 }
            )
        ) { selectedPlan in
            UniversalCheckoutSheet(
                title: selectedPlan.title,
                subtitle: "\(selectedPlan.subtitle) • \(selectedPlan.billingPeriod.capitalized)",
                totalAmount: selectedPlan.priceAed,
                purpose: "subscription_\(selectedPlan.slug)",
                allowWalletDirect: true,
                onSuccess: { completion in
                    Task { await completePlanActivation(selectedPlan, completion: completion) }
                }
            )
        }
        .fullScreenCover(
            item: Binding(
                get: { AppConfig.APPLE_SDK_ENABLED ? hostedWebTarget : nil },
                set: { hostedWebTarget = $0 }
            )
        ) { target in
            StripeCheckoutWebViewModal(
                url: target.url,
                initialSessionId: target.sessionId,
                onSuccess: { resolvedSid in
                    hostedWebTarget = nil
                    Task {
                        do {
                            statusBanner = try await SubscriptionCheckoutHelper.confirmHostedWebSubscription(
                                target: target,
                                resolvedSessionId: resolvedSid
                            )
                            await loadHubStatus()
                        } catch {
                            errorBanner = (error as? ApiError)?.message ?? error.localizedDescription
                        }
                    }
                },
                onCancel: {
                    hostedWebTarget = nil
                    errorBanner = "Stripe checkout was cancelled."
                }
            )
        }
        .task {
            await loadHubStatus()
        }
    }

    private func loadHubStatus() async {
        await walletVm.fetchBalance()
        guard let res = try? await api.get("/messenger/subscription/hub-status") else { return }
        isActive = res.bool("is_active")
        activeBadge = res.string("active_badge")
        renewalDate = res.string("renewal_date")
        completedBookingsCount = res.int("completed_bookings_count", default: res.int("monthly_bookings_count", default: res.int("bookings_count", default: completedBookingsCount)))
        let serverCatalog = res.jsonArray("catalog")
        if !serverCatalog.isEmpty {
            let defaults = SubscriptionCheckoutHelper.defaultBadgePlans()
            plans = serverCatalog.enumerated().compactMap { idx, item in
                let slug = item.string("slug", default: "plan_\(idx)")
                let lowerSlug = slug.lowercased()
                if lowerSlug.contains("doctor") || lowerSlug.contains("healthcare") || lowerSlug.contains("technician") || lowerSlug.contains("maintenance") {
                    return nil
                }
                let match = defaults.first(where: { $0.slug == slug })
                let feats = (item.value("features").array as? [String]) ?? match?.features ?? ["Verified Lipslay Membership Perk"]
                return SubscriptionPlanCatalogItem(
                    id: slug,
                    slug: slug,
                    title: item.string("title", default: match?.title ?? slug.capitalized),
                    subtitle: match?.subtitle ?? "Monthly Verified Plan",
                    priceAed: item.double("price_aed", default: match?.priceAed ?? 35),
                    billingPeriod: item.string("billing_period", default: "monthly"),
                    badgeColorHex: match?.badgeColorHex ?? 0xE11D48,
                    iconName: match?.iconName ?? "checkmark.seal.fill",
                    freeUnlockBookingsThreshold: match?.freeUnlockBookingsThreshold ?? 0,
                    isCurrent: item.bool("is_current"),
                    features: feats
                )
            }
        }
    }

    private func completePlanActivation(_ plan: SubscriptionPlanCatalogItem, completion: UniversalCheckoutCompletion) async {
        busySlug = plan.slug
        errorBanner = nil
        statusBanner = nil
        do {
            let result = try await SubscriptionCheckoutHelper.finalizePlanAfterCheckout(plan: plan, completion: completion)
            switch result {
            case .activated(let message):
                statusBanner = message
                await loadHubStatus()
            case .needsHostedWebCheckout(let webTarget):
                hostedWebTarget = webTarget
            }
        } catch {
            errorBanner = (error as? ApiError)?.message ?? error.localizedDescription
        }
        busySlug = nil
    }

    private func claimMilestoneUnlock(_ plan: SubscriptionPlanCatalogItem) async {
        busySlug = plan.slug
        errorBanner = nil
        statusBanner = nil
        do {
            statusBanner = try await SubscriptionCheckoutHelper.claimFreeMilestoneUnlock(plan: plan)
            await loadHubStatus()
        } catch {
            errorBanner = (error as? ApiError)?.message ?? error.localizedDescription
        }
        busySlug = nil
    }

    private func cancelSubscription() async {
        do {
            let res = try await api.post("/messenger/subscription/cancel", [:])
            statusBanner = res.string("message", default: "Auto-renewal cancelled.")
            await loadHubStatus()
        } catch {
            errorBanner = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }
}

// MARK: - 2. Badge Store Sheet (`BadgeStoreSheet.kt`)

struct BadgeStoreSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var plans: [SubscriptionPlanCatalogItem] = SubscriptionCheckoutHelper.defaultBadgePlans()
    @State private var completedBookingsCount: Int = 0
    @State private var checkoutTargetPlan: SubscriptionPlanCatalogItem?
    @State private var hostedWebTarget: SubscriptionHostedWebTarget?
    @State private var busySlug: String?
    @State private var unlockedTitle: String?
    @State private var errorText: String?

    private let api = AppEnvironment.shared.api

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(AppConfig.APPLE_SDK_ENABLED
                         ? "Stand out in Search, Reels & Messenger with an official verified beauty or VIP badge. Pay via Lipslay Wallet or Live Stripe 3DS Card."
                         : "Earn verified beauty & creator badges automatically through completed UAE salon bookings and account milestones.")
                        .font(.bodySmall)
                        .foregroundStyle(LipslayPalette.mute)

                    if let unlocked = unlockedTitle {
                        HStack(spacing: 10) {
                            Image(systemName: "sparkles")
                                .foregroundStyle(LipslayPalette.emerald)
                            Text("\(unlocked) is now active on your profile!")
                                .font(.bodySmall.weight(.bold))
                                .foregroundStyle(LipslayPalette.emerald)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LipslayPalette.emerald.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                    }

                    if let err = errorText {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(LipslayPalette.danger)
                    }

                    ForEach(plans) { plan in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 12) {
                                ZStack {
                                    Circle()
                                        .fill(Color(hex: plan.badgeColorHex).opacity(0.16))
                                        .frame(width: 44, height: 44)
                                    Image(systemName: plan.iconName)
                                        .foregroundStyle(Color(hex: plan.badgeColorHex))
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(plan.title)
                                        .font(.titleSmall)
                                        .foregroundStyle(LipslayPalette.ink)
                                    Text(plan.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(LipslayPalette.mute)
                                }
                                Spacer()
                                if AppConfig.APPLE_SDK_ENABLED {
                                    Text("AED \(Int(plan.priceAed))/mo")
                                        .font(.subheadline.weight(.heavy))
                                        .foregroundStyle(LipslayPalette.coral)
                                } else {
                                    Text(plan.isCurrent ? "EARNED" : "BADGE")
                                        .font(.caption2.weight(.heavy))
                                        .foregroundStyle(plan.isCurrent ? .white : LipslayPalette.emerald)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(plan.isCurrent ? LipslayPalette.emerald : LipslayPalette.emerald.opacity(0.14))
                                        .clipShape(Capsule())
                                }
                            }

                            if plan.freeUnlockBookingsThreshold > 0 {
                                Text("🎁 Free automatic unlock when you complete \(plan.freeUnlockBookingsThreshold)+ monthly bookings!")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(LipslayPalette.emerald)

                                if !AppConfig.APPLE_SDK_ENABLED {
                                    ProgressView(
                                        value: Double(min(completedBookingsCount, plan.freeUnlockBookingsThreshold)),
                                        total: Double(max(1, plan.freeUnlockBookingsThreshold))
                                    )
                                    .tint(LipslayPalette.emerald)
                                    Text("Progress: \(min(completedBookingsCount, plan.freeUnlockBookingsThreshold)) / \(plan.freeUnlockBookingsThreshold) Completed Bookings")
                                        .font(.caption2)
                                        .foregroundStyle(LipslayPalette.mute)
                                }
                            }

                            if AppConfig.APPLE_SDK_ENABLED {
                                LipslayPrimaryButton(
                                    title: "Get \(plan.title) (Wallet / Card)",
                                    icon: "checkmark.seal.fill",
                                    enabled: busySlug == nil,
                                    busy: busySlug == plan.slug
                                ) {
                                    errorText = nil
                                    checkoutTargetPlan = plan
                                }
                            } else if !plan.isCurrent && plan.freeUnlockBookingsThreshold > 0 && completedBookingsCount >= plan.freeUnlockBookingsThreshold {
                                LipslayPrimaryButton(
                                    title: "Claim Free Milestone Unlock",
                                    icon: "gift.fill",
                                    enabled: busySlug == nil,
                                    busy: busySlug == plan.slug
                                ) {
                                    Task { await claimBadgeMilestone(plan) }
                                }
                            } else {
                                HStack(spacing: 8) {
                                    Image(systemName: plan.isCurrent ? "checkmark.seal.fill" : "rosette")
                                        .foregroundStyle(LipslayPalette.emerald)
                                    Text(plan.isCurrent ? "Earned & Active on Your Profile" : "Earned via Completed Bookings / Active Account Status")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(LipslayPalette.emerald)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(LipslayPalette.emerald.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                            }
                        }
                        .padding(14)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    }
                }
                .padding(16)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Verified Badge Store")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(
                item: Binding(
                    get: { AppConfig.APPLE_SDK_ENABLED ? checkoutTargetPlan : nil },
                    set: { checkoutTargetPlan = $0 }
                )
            ) { selectedPlan in
                UniversalCheckoutSheet(
                    title: selectedPlan.title,
                    subtitle: selectedPlan.subtitle,
                    totalAmount: selectedPlan.priceAed,
                    purpose: "badge_\(selectedPlan.slug)",
                    allowWalletDirect: true,
                    onSuccess: { completion in
                        Task { await finalizeBadge(selectedPlan, completion: completion) }
                    }
                )
            }
            .fullScreenCover(
                item: Binding(
                    get: { AppConfig.APPLE_SDK_ENABLED ? hostedWebTarget : nil },
                    set: { hostedWebTarget = $0 }
                )
            ) { target in
                StripeCheckoutWebViewModal(
                    url: target.url,
                    initialSessionId: target.sessionId,
                    onSuccess: { resolvedSid in
                        hostedWebTarget = nil
                        Task {
                            do {
                                _ = try await SubscriptionCheckoutHelper.confirmHostedWebSubscription(
                                    target: target,
                                    resolvedSessionId: resolvedSid
                                )
                                unlockedTitle = target.title
                            } catch {
                                errorText = (error as? ApiError)?.message ?? error.localizedDescription
                            }
                        }
                    },
                    onCancel: {
                        hostedWebTarget = nil
                        errorText = "Stripe checkout was cancelled."
                    }
                )
            }
            .task {
                if let res = try? await api.get("/subscription/plans") {
                    completedBookingsCount = res.int("completed_bookings_count", default: res.int("monthly_bookings_count", default: completedBookingsCount))
                    let arr = res.jsonArray("plans")
                    if !arr.isEmpty {
                        let defaults = SubscriptionCheckoutHelper.defaultBadgePlans()
                        let filtered = arr.enumerated().compactMap { idx, p -> SubscriptionPlanCatalogItem? in
                            let slug = p.string("slug", default: "badge_\(idx)")
                            let l = slug.lowercased()
                            if l.contains("doctor") || l.contains("healthcare") || l.contains("technician") || l.contains("maintenance") {
                                return nil
                            }
                            let fallback = defaults.first(where: { $0.slug == slug })
                            return SubscriptionPlanCatalogItem(
                                id: slug,
                                slug: slug,
                                title: p.string("title", default: fallback?.title ?? slug.capitalized),
                                subtitle: p.string("designation_title", default: fallback?.subtitle ?? "Verified Badge"),
                                priceAed: p.double("price_aed", default: fallback?.priceAed ?? 49),
                                billingPeriod: "monthly",
                                badgeColorHex: fallback?.badgeColorHex ?? 0xE11D48,
                                iconName: fallback?.iconName ?? "checkmark.seal.fill",
                                freeUnlockBookingsThreshold: p.int("monthly_order_threshold_count", default: fallback?.freeUnlockBookingsThreshold ?? 0),
                                isCurrent: p.bool("is_current"),
                                features: fallback?.features ?? []
                            )
                        }
                        if !filtered.isEmpty {
                            plans = filtered
                        }
                    }
                }
            }
        }
    }

    private func claimBadgeMilestone(_ plan: SubscriptionPlanCatalogItem) async {
        busySlug = plan.slug
        errorText = nil
        do {
            _ = try await SubscriptionCheckoutHelper.claimFreeMilestoneUnlock(plan: plan)
            unlockedTitle = plan.title
        } catch {
            errorText = (error as? ApiError)?.message ?? error.localizedDescription
        }
        busySlug = nil
    }

    private func finalizeBadge(_ plan: SubscriptionPlanCatalogItem, completion: UniversalCheckoutCompletion) async {
        busySlug = plan.slug
        errorText = nil
        do {
            let result = try await SubscriptionCheckoutHelper.finalizePlanAfterCheckout(plan: plan, completion: completion)
            switch result {
            case .activated:
                unlockedTitle = plan.title
            case .needsHostedWebCheckout(let webTarget):
                hostedWebTarget = webTarget
            }
        } catch {
            errorText = (error as? ApiError)?.message ?? error.localizedDescription
        }
        busySlug = nil
    }
}

// MARK: - 3. Lipslay VIP Paywall & Loyalty Spend Sheet (`LipslayVipPaywallSheet.kt`)

struct LipslayVipPaywallSheetView: View {
    @State private var currentSpend: Double = 0
    @State private var targetSpend: Double = 735
    @State private var isVip: Bool = false
    @State private var priceAed: Double = 35
    @State private var isBusy = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var showBadgeStore = false
    @State private var showCheckoutSheet = false
    @State private var hostedWebTarget: SubscriptionHostedWebTarget?

    private let api = AppEnvironment.shared.api

    var remainingToFree: Double {
        max(0, targetSpend - currentSpend)
    }

    private var vipPlanItem: SubscriptionPlanCatalogItem {
        SubscriptionPlanCatalogItem(
            id: "vip_customer",
            slug: "vip_customer",
            title: "Lipslay VIP Sanctuary",
            subtitle: "Gold VIP Crown & Zero Peak Fees",
            priceAed: priceAed,
            billingPeriod: "monthly",
            badgeColorHex: 0xD4AF37,
            iconName: "crown.fill",
            freeUnlockBookingsThreshold: 0,
            isCurrent: isVip,
            features: []
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Image(systemName: "crown.fill")
                            .font(.title2)
                            .foregroundStyle(LipslayPalette.luxeGoldChampagne)
                        Text(isVip ? "VIP SANCTUARY UNLOCKED" : "MONTHLY SPEND VIP GOAL")
                            .font(.labelLarge)
                            .foregroundStyle(LipslayPalette.luxeGoldChampagne)
                        Spacer()
                    }

                    Text("AED \(Int(currentSpend)) / AED \(Int(targetSpend))")
                        .font(.headlineMedium)
                        .foregroundStyle(.white)

                    ProgressView(value: min(currentSpend, targetSpend), total: max(1, targetSpend))
                        .tint(LipslayPalette.luxeGoldChampagne)

                    Text(remainingToFree == 0
                         ? "Congratulations! Your 30-day salon booking spend unlocked FREE VIP Sanctuary status."
                         : (AppConfig.APPLE_SDK_ENABLED
                            ? "Spend AED \(Int(remainingToFree)) more on bookings this month for FREE VIP, or unlock instantly via Lipslay Wallet / Live Stripe Card for AED \(Int(priceAed))/mo."
                            : "Spend AED \(Int(remainingToFree)) more on completed UAE salon bookings this month to earn FREE VIP Sanctuary status."))
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.88))
                }
                .padding(20)
                .background(LipslayGradients.luxeDarkBackdrop)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))

                VStack(alignment: .leading, spacing: 12) {
                    Text("Exclusive VIP Perks")
                        .font(.titleMedium)
                        .foregroundStyle(LipslayPalette.ink)

                    vipPerkRow(icon: "crown.fill", title: "Gold VIP Crown Badge", sub: "Displayed beside your name in Messenger & Reviews")
                    vipPerkRow(icon: "video.badge.plus", title: "4K HD Video & 80MB Media", sub: "Send crystal-clear bridal & inspiration videos in Chat")
                    vipPerkRow(icon: "waveform", title: "60-Minute Studio Voice Notes", sub: "Extended voice consultations with specialists")
                    vipPerkRow(icon: "sparkles", title: "Priority Female Specialist Dispatch", sub: "Zero peak-hour surcharges & loyalty tier stacking")
                }
                .padding(16)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

                if let msg = statusMessage {
                    Text(msg)
                        .font(.bodySmall.weight(.semibold))
                        .foregroundStyle(LipslayPalette.emerald)
                }

                if let err = errorMessage {
                    Text(err)
                        .font(.bodySmall)
                        .foregroundStyle(LipslayPalette.danger)
                }

                if !isVip {
                    if AppConfig.APPLE_SDK_ENABLED {
                        LipslayPrimaryButton(
                            title: "Unlock VIP • AED \(Int(priceAed))/mo (Wallet / Card)",
                            icon: "crown.fill",
                            busy: isBusy
                        ) {
                            errorMessage = nil
                            statusMessage = nil
                            showCheckoutSheet = true
                        }
                    } else if remainingToFree == 0 {
                        LipslayPrimaryButton(
                            title: "Claim Free Milestone Unlock",
                            icon: "gift.fill",
                            busy: isBusy
                        ) {
                            Task {
                                isBusy = true
                                errorMessage = nil
                                do {
                                    statusMessage = try await SubscriptionCheckoutHelper.claimFreeMilestoneUnlock(plan: vipPlanItem)
                                    isVip = true
                                } catch {
                                    errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
                                }
                                isBusy = false
                            }
                        }
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: "rosette")
                                .foregroundStyle(LipslayPalette.emerald)
                            Text("Earned via Completed Bookings / Active Account Status")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(LipslayPalette.emerald)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LipslayPalette.emerald.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                    }
                }

                Button {
                    showBadgeStore = true
                } label: {
                    HStack {
                        Image(systemName: "rosette")
                        Text("Browse All Verified Beauty & Creator Badges")
                            .fontWeight(.semibold)
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                    .font(.bodyMedium)
                    .foregroundStyle(LipslayPalette.ink)
                    .padding(16)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md))
                }
                .buttonStyle(.plain)
            }
            .padding(16)
        }
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .navigationTitle("Lipslay VIP Sanctuary")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showBadgeStore) {
            BadgeStoreSheetView()
        }
        .sheet(
            isPresented: Binding(
                get: { AppConfig.APPLE_SDK_ENABLED && showCheckoutSheet },
                set: { showCheckoutSheet = $0 }
            )
        ) {
            UniversalCheckoutSheet(
                title: "Lipslay VIP Sanctuary",
                subtitle: "Monthly Gold VIP Membership",
                totalAmount: priceAed,
                purpose: "subscription_vip_customer",
                allowWalletDirect: true,
                onSuccess: { completion in
                    Task { await finalizeVip(completion: completion) }
                }
            )
        }
        .fullScreenCover(
            item: Binding(
                get: { AppConfig.APPLE_SDK_ENABLED ? hostedWebTarget : nil },
                set: { hostedWebTarget = $0 }
            )
        ) { target in
            StripeCheckoutWebViewModal(
                url: target.url,
                initialSessionId: target.sessionId,
                onSuccess: { resolvedSid in
                    hostedWebTarget = nil
                    Task {
                        do {
                            statusMessage = try await SubscriptionCheckoutHelper.confirmHostedWebSubscription(
                                target: target,
                                resolvedSessionId: resolvedSid
                            )
                            isVip = true
                        } catch {
                            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
                        }
                    }
                },
                onCancel: {
                    hostedWebTarget = nil
                    errorMessage = "Stripe checkout was cancelled."
                }
            )
        }
        .task {
            if let res = try? await api.get("/messenger/vip-loyalty-status") {
                currentSpend = res.double("current_spend", default: res.double("spend_30d", default: 0))
                targetSpend = res.double("target_spend", default: 735)
                isVip = res.bool("is_vip")
                priceAed = res.double("discounted_price", default: res.double("base_price", default: 35))
            }
        }
    }

    private func vipPerkRow(icon: String, title: String, sub: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(LipslayPalette.luxeGold)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.bodyMedium.weight(.semibold)).foregroundStyle(LipslayPalette.ink)
                Text(sub).font(.caption).foregroundStyle(LipslayPalette.mute)
            }
        }
    }

    private func finalizeVip(completion: UniversalCheckoutCompletion) async {
        isBusy = true
        statusMessage = nil
        errorMessage = nil
        do {
            let result = try await SubscriptionCheckoutHelper.finalizePlanAfterCheckout(plan: vipPlanItem, completion: completion)
            switch result {
            case .activated(let msg):
                statusMessage = msg
                isVip = true
            case .needsHostedWebCheckout(let webTarget):
                hostedWebTarget = webTarget
            }
        } catch {
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
        }
        isBusy = false
    }
}

// MARK: - 4. CRM Pro Upgrade Paywall Sheet (`CrmUpgradePaywallSheet.kt`)

struct CrmUpgradePaywallSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var isBusy = false
    @State private var statusText: String?
    @State private var errorMessage: String?
    @State private var showCheckoutSheet = false
    @State private var hostedWebTarget: SubscriptionHostedWebTarget?

    private var crmPlanItem: SubscriptionPlanCatalogItem {
        SubscriptionPlanCatalogItem(
            id: "crm_pro",
            slug: "crm_pro",
            title: "Messenger CRM Pro",
            subtitle: "Lead Tags, Stages & Priority Inbox",
            priceAed: 19,
            billingPeriod: "monthly",
            badgeColorHex: 0x2563EB,
            iconName: "tray.full.fill",
            freeUnlockBookingsThreshold: 0,
            isCurrent: false,
            features: []
        )
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("MESSENGER CRM PRO")
                        .font(.labelLarge)
                        .foregroundStyle(LipslayPalette.navBlue)
                    Text("Organize Every Salon Inquiry & Client Thread")
                        .font(.headlineSmall)
                        .foregroundStyle(LipslayPalette.ink)
                    Text(AppConfig.APPLE_SDK_ENABLED
                         ? "AED 19 / month • Pay via Lipslay Wallet or Live Stripe Card"
                         : "Included with Active Partner & Verified Account Status")
                        .font(.titleSmall)
                        .foregroundStyle(LipslayPalette.coral)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Label("Unlimited Custom Lead Tags & Stages (Hot Lead, Bridal, Booked)", systemImage: "tag.fill")
                    Label("Priority Pinned Conversations & Unread Stage Filters", systemImage: "pin.fill")
                    Label("Quick Broadcast & Follow-Up Reminders", systemImage: "bell.badge.fill")
                }
                .font(.bodyMedium)
                .foregroundStyle(LipslayPalette.ink)
                .padding(16)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md))

                if let st = statusText {
                    Text(st)
                        .font(.bodySmall.weight(.semibold))
                        .foregroundStyle(LipslayPalette.emerald)
                }

                if let err = errorMessage {
                    Text(err)
                        .font(.bodySmall)
                        .foregroundStyle(LipslayPalette.danger)
                }

                Spacer()

                if AppConfig.APPLE_SDK_ENABLED {
                    LipslayPrimaryButton(
                        title: "Upgrade to CRM Pro • AED 19/mo",
                        icon: "bolt.fill",
                        busy: isBusy
                    ) {
                        errorMessage = nil
                        statusText = nil
                        showCheckoutSheet = true
                    }
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "rosette")
                            .foregroundStyle(LipslayPalette.emerald)
                        Text("Earned via Completed Bookings / Active Account Status")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(LipslayPalette.emerald)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LipslayPalette.emerald.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                }
            }
            .padding(20)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("CRM Pro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
            .sheet(
                isPresented: Binding(
                    get: { AppConfig.APPLE_SDK_ENABLED && showCheckoutSheet },
                    set: { showCheckoutSheet = $0 }
                )
            ) {
                UniversalCheckoutSheet(
                    title: "Messenger CRM Pro",
                    subtitle: "Monthly CRM Inbox Upgrade",
                    totalAmount: 19,
                    purpose: "subscription_crm_pro",
                    allowWalletDirect: true,
                    onSuccess: { completion in
                        Task { await finalizeCrm(completion: completion) }
                    }
                )
            }
            .fullScreenCover(
                item: Binding(
                    get: { AppConfig.APPLE_SDK_ENABLED ? hostedWebTarget : nil },
                    set: { hostedWebTarget = $0 }
                )
            ) { target in
                StripeCheckoutWebViewModal(
                    url: target.url,
                    initialSessionId: target.sessionId,
                    onSuccess: { resolvedSid in
                        hostedWebTarget = nil
                        Task {
                            do {
                                statusText = try await SubscriptionCheckoutHelper.confirmHostedWebSubscription(
                                    target: target,
                                    resolvedSessionId: resolvedSid
                                )
                            } catch {
                                errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
                            }
                        }
                    },
                    onCancel: {
                        hostedWebTarget = nil
                        errorMessage = "Stripe checkout was cancelled."
                    }
                )
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func finalizeCrm(completion: UniversalCheckoutCompletion) async {
        isBusy = true
        statusText = nil
        errorMessage = nil
        do {
            let result = try await SubscriptionCheckoutHelper.finalizePlanAfterCheckout(plan: crmPlanItem, completion: completion)
            switch result {
            case .activated(let msg):
                statusText = msg
            case .needsHostedWebCheckout(let webTarget):
                hostedWebTarget = webTarget
            }
        } catch {
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
        }
        isBusy = false
    }
}
