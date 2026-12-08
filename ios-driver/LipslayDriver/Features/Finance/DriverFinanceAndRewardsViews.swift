import SwiftUI
import WebKit
import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

// MARK: - Phase 1 Universal Checkout Purpose
enum DriverCheckoutPurpose: Identifiable {
    case walletTopUp(amount: Double)
    case powerPass(multiplier: Int, amount: Double)
    case performanceBonus(amount: Double)
    case custom(title: String, amount: Double, endpoint: String, payload: [String: Any])

    var id: String {
        switch self {
        case .walletTopUp(let amt): return "topup_\(amt)"
        case .powerPass(let mult, _): return "powerpass_\(mult)"
        case .performanceBonus(let amt): return "perfbonus_\(amt)"
        case .custom(let title, let amt, _, _): return "custom_\(title)_\(amt)"
        }
    }

    var title: String {
        switch self {
        case .walletTopUp:
            return "Lipslay Wallet Top-Up"
        case .powerPass(let m, _):
            return "\(m)x Power Pass Pool (\(DriverMoney.format(Double(m * 100))) → \(DriverMoney.format(Double(m * 200))))"
        case .performanceBonus:
            return "2x Performance Bonus Contract"
        case .custom(let t, _, _, _):
            return t
        }
    }

    var amount: Double {
        switch self {
        case .walletTopUp(let amt): return amt
        case .powerPass(_, let amt): return amt
        case .performanceBonus(let amt): return amt
        case .custom(_, let amt, _, _): return amt
        }
    }

    var isWalletTopUp: Bool {
        if case .walletTopUp = self { return true }
        return false
    }

    var allowsWalletPayment: Bool {
        switch self {
        case .walletTopUp:
            return false
        default:
            return true
        }
    }

    var isDigitalIapGated: Bool {
        switch self {
        case .powerPass, .performanceBonus:
            return true
        case .custom(_, _, let endpoint, _):
            return endpoint.contains("/v1/broadcast/purchase")
        case .walletTopUp:
            return false
        }
    }
}

// MARK: - Payment Receipt Model (`LOCK-163` Celebration / Receipt Dialog)
private struct DriverPaymentReceipt: Identifiable {
    let id = UUID()
    let title: String
    let amount: Double
    let methodLabel: String
    let referenceId: String
    let timestamp: String
    let updatedWalletBalance: Double
}

// MARK: - Embedded Hosted Stripe Checkout WebView (`WKWebView` Fallback)
struct DriverThreeDSWebView: UIViewRepresentable {
    let url: URL
    let onReturnDetected: (URL) -> Void

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onReturnDetected: (URL) -> Void
        private var didComplete = false

        init(onReturnDetected: @escaping (URL) -> Void) {
            self.onReturnDetected = onReturnDetected
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let navUrl = navigationAction.request.url {
                let abs = navUrl.absoluteString.lowercased()
                if !didComplete && (
                    abs.contains("3ds-callback") ||
                    abs.contains("payment/success") ||
                    abs.contains("stripe/success") ||
                    abs.contains("stripe_status=success") ||
                    abs.contains("topup/success") ||
                    abs.contains("rewards/success") ||
                    abs.contains("redirect_status=succeeded")
                ) {
                    didComplete = true
                    onReturnDetected(navUrl)
                }
            }
            decisionHandler(.allow)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onReturnDetected: onReturnDetected)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

// MARK: - Universal Real-Time Stripe + Lipslay Wallet Checkout Sheet (`LOCK-163`)
struct DriverUniversalCheckoutSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var session: DriverSessionStore

    let purpose: DriverCheckoutPurpose
    let onSuccess: () -> Void

    @State private var paymentMode: String = "card" // "wallet" or "card"
    @State private var liveWalletBalance: Double = 0.0
    @State private var isLoadingWallet: Bool = true

    // Wallet Top-Up Presets & Custom AED 10–50,000 (`LOCK-163`)
    @State private var customTopUpInput: String = ""
    private let topUpPresets: [Double] = [50, 100, 250, 500, 1000]

    // Real-Time Inline Stripe Card Form Fields (`LOCK-163`)
    @State private var cardholderName: String = ""
    @State private var cardNumber: String = ""
    @State private var cardExpiry: String = ""
    @State private var cardCvc: String = ""

    @State private var isProcessing: Bool = false
    @State private var errorMessage: String?
    @State private var statusMessage: String?

    // Stripe SDK / Hosted Checkout State
    @State private var activeWebUrl: URL?
    @State private var pendingPaymentIntentId: String = ""
    @State private var pendingSessionId: String = ""
    @State private var cachedStripePublishableKey: String = ""
    @State private var completedReceipt: DriverPaymentReceipt?

    private var effectiveAmount: Double {
        if purpose.isWalletTopUp {
            let clean = customTopUpInput.trimmingCharacters(in: .whitespacesAndNewlines)
            if let parsed = Double(clean), parsed > 0 {
                return parsed
            }
        }
        return purpose.amount
    }

    private var detectedCardBrand: String {
        let digits = cardNumber.filter { $0.isNumber }
        if digits.hasPrefix("4") { return "VISA" }
        if digits.hasPrefix("5") || digits.hasPrefix("2") { return "MASTERCARD" }
        if digits.hasPrefix("34") || digits.hasPrefix("37") { return "AMEX" }
        return "VISA · MC · AMEX"
    }

    var body: some View {
        NavigationStack {
            Group {
                if let receipt = completedReceipt {
                    celebrationReceiptView(receipt)
                } else if let webUrl = activeWebUrl {
                    VStack(spacing: 0) {
                        HStack {
                            Image(systemName: "lock.shield.fill")
                                .foregroundStyle(DriverPalette.emerald)
                            Text("🔒 3DS Encrypted Bank Checkout")
                                .font(.caption.bold())
                            Spacer()
                            Button("Verify Payment") {
                                Task { await finalizeServerVerification(callbackUrl: nil) }
                            }
                            .font(.caption.bold())
                            .foregroundStyle(DriverPalette.navBlue)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color(.secondarySystemGroupedBackground))

                        DriverThreeDSWebView(url: webUrl) { returnUrl in
                            Task {
                                await finalizeServerVerification(callbackUrl: returnUrl)
                            }
                        }
                    }
                } else {
                    let appleIapSdkEnabled = false
                    if purpose.isDigitalIapGated && !appleIapSdkEnabled {
                        VStack(spacing: 14) {
                            Image(systemName: "trophy.fill")
                                .font(.system(size: 40))
                                .foregroundStyle(DriverPalette.gold)
                            Text(purpose.title)
                                .font(.headline.bold())
                                .multilineTextAlignment(.center)
                            Text("Fleet tiers and milestone trackers are read-only on iOS.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            DriverPrimaryButton(title: "Done", icon: "checkmark.circle.fill", useNavy: true) {
                                dismiss()
                            }
                        }
                        .padding(24)
                    } else {
                        checkoutFormBody
                    }
                }
            }
            .navigationTitle(completedReceipt == nil ? "Secure Checkout" : "Payment Confirmed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if completedReceipt == nil {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
            .task {
                cardholderName = session.name
                if purpose.isWalletTopUp {
                    customTopUpInput = String(format: "%.0f", max(10, purpose.amount))
                }
                paymentMode = (purpose.allowsWalletPayment && session.walletBalance >= purpose.amount) ? "wallet" : "card"
                await refreshWalletAndStripeKey()
            }
        }
    }

    private var checkoutFormBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Order / Top-Up Summary Header
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(purpose.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.9))
                        Spacer()
                        Text("🔒 3DS Encrypted")
                            .font(.system(size: 10.5, weight: .heavy))
                            .foregroundStyle(DriverPalette.inkDark)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(DriverPalette.gold)
                            .clipShape(Capsule())
                    }
                    Text(DriverMoney.format(effectiveAmount))
                        .font(.system(size: 30, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                    HStack(spacing: 6) {
                        Image(systemName: "wallet.pass.fill")
                            .font(.caption2)
                        Text(isLoadingWallet ? "Syncing wallet..." : "Available Lipslay Wallet: \(DriverMoney.format(liveWalletBalance))")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(DriverPalette.emerald)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DriverPalette.navyGradient)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                // Preset Chips + Custom AED 10–50,000 for Wallet Top-Up (`LOCK-163`)
                if purpose.isWalletTopUp {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Select or Enter Top-Up Amount (AED 10 – 50,000)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(topUpPresets, id: \.self) { preset in
                                    let selected = abs(effectiveAmount - preset) < 0.01
                                    Button {
                                        customTopUpInput = String(format: "%.0f", preset)
                                    } label: {
                                        Text("AED \(Int(preset))")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(selected ? .white : DriverPalette.navBlue)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 8)
                                            .background(selected ? DriverPalette.navBlue : DriverPalette.navBlue.opacity(0.11))
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        HStack(spacing: 8) {
                            Text("AED")
                                .font(.subheadline.bold())
                                .foregroundStyle(.secondary)
                            TextField("Custom Amount (10 – 50,000)", text: $customTopUpInput)
                                .keyboardType(.decimalPad)
                                .font(.subheadline.bold())
                        }
                        .padding(12)
                        .background(Color(.secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }

                // Payment Method Picker (Lipslay Wallet vs Debit / Credit Card — Zero Fake Apple Pay Labels!)
                if purpose.allowsWalletPayment {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Payment Method")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                        Picker("Method", selection: $paymentMode) {
                            Text("Debit / Credit Card").tag("card")
                            Text("Lipslay Wallet (\(DriverMoney.format(liveWalletBalance)))").tag("wallet")
                        }
                        .pickerStyle(.segmented)
                    }
                }

                if paymentMode == "wallet" && purpose.allowsWalletPayment {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: liveWalletBalance >= effectiveAmount ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(liveWalletBalance >= effectiveAmount ? DriverPalette.emerald : DriverPalette.amber)
                            Text(liveWalletBalance >= effectiveAmount
                                 ? "Instant atomic deduction from your Lipslay Driver Wallet."
                                 : "Insufficient wallet balance (\(DriverMoney.format(liveWalletBalance))). Switch to Debit / Credit Card above.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                } else {
                    // LOCK-163 Real-Time Inline Card Form (`STPPaymentIntentParams` + `STPPaymentHandler` 3DS2)
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Label("Real-Time Card Checkout", systemImage: "creditcard.fill")
                                .font(.subheadline.bold())
                            Spacer()
                            Text(detectedCardBrand)
                                .font(.system(size: 10, weight: .heavy))
                                .foregroundStyle(DriverPalette.navBlue)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(DriverPalette.navBlue.opacity(0.10))
                                .clipShape(Capsule())
                        }

                        TextField("Card Number (16 digits)", text: $cardNumber)
                            .keyboardType(.numberPad)
                            .textContentType(.creditCardNumber)
                            .onChange(of: cardNumber) { _, val in
                                cardNumber = Self.formatCardNumber(val)
                            }
                            .padding(12)
                            .background(Color(.tertiarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 10))

                        HStack(spacing: 10) {
                            TextField("MM/YY", text: $cardExpiry)
                                .keyboardType(.numberPad)
                                .onChange(of: cardExpiry) { _, val in
                                    cardExpiry = Self.formatExpiry(val)
                                }
                                .padding(12)
                                .background(Color(.tertiarySystemGroupedBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 10))

                            SecureField("CVC/CVV", text: $cardCvc)
                                .keyboardType(.numberPad)
                                .onChange(of: cardCvc) { _, val in
                                    cardCvc = String(val.filter { $0.isNumber }.prefix(4))
                                }
                                .padding(12)
                                .background(Color(.tertiarySystemGroupedBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }

                        TextField("Cardholder Name", text: $cardholderName)
                            .textContentType(.name)
                            .padding(12)
                            .background(Color(.tertiarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 10))

                        HStack(spacing: 6) {
                            Text("🔒 3DS Encrypted")
                                .font(.caption2.weight(.heavy))
                                .foregroundStyle(DriverPalette.emerald)
                            Text("· Tokenized in-app via official Stripe iOS SDK")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(16)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(DriverPalette.danger)
                }
                if let statusMessage {
                    Text(statusMessage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(DriverPalette.emerald)
                }

                DriverPrimaryButton(
                    title: isProcessing
                        ? "Processing Secure Payment..."
                        : (paymentMode == "wallet"
                           ? "Pay \(DriverMoney.format(effectiveAmount)) with Lipslay Wallet"
                           : "Pay \(DriverMoney.format(effectiveAmount)) Now"),
                    icon: paymentMode == "wallet" ? "bolt.fill" : "lock.shield.fill",
                    isLoading: isProcessing,
                    disabled: isSubmitDisabled,
                    useNavy: true
                ) {
                    Task { await submitPayment(preferPaymentSheet: false) }
                }

                if paymentMode == "card" {
                    DriverSecondaryButton(
                        title: "Open Stripe PaymentSheet",
                        icon: "creditcard.and.123",
                        tint: DriverPalette.navBlue,
                        isLoading: false,
                        disabled: isProcessing || !isAmountValid
                    ) {
                        Task { await submitPayment(preferPaymentSheet: true) }
                    }
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
    }

    // MARK: - Payment Success Celebration / Receipt Dialog (`LOCK-163`)
    private func celebrationReceiptView(_ receipt: DriverPaymentReceipt) -> some View {
        VStack(spacing: 20) {
            Spacer()

            ZStack {
                Circle()
                    .fill(DriverPalette.emerald.opacity(0.16))
                    .frame(width: 92, height: 92)
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(DriverPalette.emerald)
            }

            VStack(spacing: 6) {
                Text("Payment Verified!")
                    .font(.title2.bold())
                Text(DriverMoney.format(receipt.amount))
                    .font(.system(size: 32, weight: .heavy, design: .rounded))
                    .foregroundStyle(DriverPalette.emerald)
                Text(receipt.title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 10) {
                LabeledContent("Method", value: receipt.methodLabel)
                Divider()
                LabeledContent("Reference", value: receipt.referenceId)
                Divider()
                LabeledContent("Timestamp", value: receipt.timestamp)
                Divider()
                LabeledContent("Lipslay Wallet", value: DriverMoney.format(receipt.updatedWalletBalance))
            }
            .font(.caption.weight(.semibold))
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 24)

            Spacer()

            DriverPrimaryButton(title: "Done", icon: "checkmark.circle.fill", useNavy: true) {
                onSuccess()
                dismiss()
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
        }
        .background(Color(.systemGroupedBackground))
    }

    private var isAmountValid: Bool {
        let amt = effectiveAmount
        if purpose.isWalletTopUp {
            return amt >= 10.0 && amt <= 50_000.0
        }
        return amt > 0
    }

    private var isSubmitDisabled: Bool {
        if isProcessing || !isAmountValid { return true }
        if paymentMode == "wallet" && purpose.allowsWalletPayment {
            return liveWalletBalance < effectiveAmount
        }
        let digits = cardNumber.filter { $0.isNumber }
        let (expM, _) = Self.parseExpiryComponents(cardExpiry)
        return digits.count < 13 || cardExpiry.count < 4 || expM < 1 || expM > 12 || cardCvc.count < 3
    }

    private func refreshWalletAndStripeKey() async {
        isLoadingWallet = true
        if let res = try? await DriverApiClient.shared.get("/account/wallet") {
            let bal = res.double("balance", fallback: res.double("wallet_balance", fallback: res.object("wallet")?.double("balance") ?? session.walletBalance))
            let pk = DriverStripeService.shared.extractPublishableKey(from: res)
            await MainActor.run {
                self.liveWalletBalance = bal
                session.setWalletBalance(bal)
                if !pk.isEmpty { self.cachedStripePublishableKey = pk }
                if purpose.allowsWalletPayment && bal >= effectiveAmount {
                    self.paymentMode = "wallet"
                }
            }
        } else {
            await MainActor.run {
                self.liveWalletBalance = session.walletBalance
            }
        }

        if cachedStripePublishableKey.isEmpty {
            let resolvedPk = await DriverStripeService.shared.resolvePublishableKey()
            if !resolvedPk.isEmpty {
                await MainActor.run { self.cachedStripePublishableKey = resolvedPk }
            }
        }
        await MainActor.run { isLoadingWallet = false }
    }

    private func submitPayment(preferPaymentSheet: Bool) async {
        let appleIapSdkEnabled = false
        if purpose.isDigitalIapGated && !appleIapSdkEnabled {
            errorMessage = "Digital tier upgrades are read-only in this version."
            return
        }
        guard isAmountValid else {
            errorMessage = "Please enter an amount between AED 10 and AED 50,000."
            return
        }
        isProcessing = true
        errorMessage = nil
        statusMessage = nil

        if paymentMode == "wallet" && purpose.allowsWalletPayment && !preferPaymentSheet {
            await executeWalletPurchase()
            return
        }

        await executeStripeCardPurchase(preferPaymentSheet: preferPaymentSheet)
    }

    private func executeWalletPurchase() async {
        let amt = effectiveAmount

        do {
            let res: DriverJSON
            switch purpose {
            case .powerPass(let mult, _):
                res = try await DriverApiClient.shared.post("/v1/universal/rewards/purchase", body: [
                    "quantity": mult,
                    "multiplier": mult,
                    "units": mult,
                    "amount": amt,
                    "payment_method": "wallet"
                ])
            case .performanceBonus:
                let uid = session.userId
                if let primary = try? await DriverApiClient.shared.post("/driver/performance-bonus/buy", body: ["user_id": uid, "payment_method": "wallet"]) {
                    res = primary
                } else {
                    res = try await DriverApiClient.shared.post("/buyPerformanceBonus", body: ["user_id": uid])
                }
            case .custom(_, _, let endpoint, var payload):
                payload["payment_method"] = "wallet"
                res = try await DriverApiClient.shared.post(endpoint, body: payload)
            case .walletTopUp:
                throw DriverApiError.message("Wallet top-up requires a debit or credit card.", 422)
            }

            await refreshWalletAndStripeKey()
            let ref = res.string("reference", fallback: "WLT-\(Int(Date().timeIntervalSince1970))")
            self.isProcessing = false
            showCelebrationReceipt(amount: amt, methodLabel: "Lipslay Wallet", referenceId: ref)
        } catch {
            self.errorMessage = error.localizedDescription
            self.isProcessing = false
        }
    }

    private func executeStripeCardPurchase(preferPaymentSheet: Bool) async {
        let amt = effectiveAmount

        do {
            var resolvedPk = cachedStripePublishableKey
            if resolvedPk.isEmpty {
                resolvedPk = await DriverStripeService.shared.resolvePublishableKey()
            }

            let (expMonth, expYear) = Self.parseExpiryComponents(cardExpiry)
            var createdPmId: String = ""

            // Step 1: Tokenize inline card into a real `pm_...` PaymentMethod when inline form is used and PK is ready
            if !preferPaymentSheet && resolvedPk.hasPrefix("pk_") {
                createdPmId = try await DriverStripeService.shared.createCardPaymentMethod(
                    cardNumber: cardNumber,
                    expMonth: expMonth,
                    expYear: expYear,
                    cvc: cardCvc,
                    cardholderName: cardholderName,
                    publishableKey: resolvedPk
                )
            }

            // Step 2: Create or confirm PaymentIntent on Lipslay backend (`card_direct` + `payment_method_id`)
            let initRes = try await createBackendPaymentIntent(amount: amt, paymentMethodId: createdPmId)
            let dataObj = initRes.object("data") ?? initRes

            let extractedPk = DriverStripeService.shared.extractPublishableKey(from: initRes)
            if !extractedPk.isEmpty {
                resolvedPk = extractedPk
                self.cachedStripePublishableKey = extractedPk
            }

            let clientSecret = dataObj.string(
                "client_secret",
                fallback: dataObj.string("clientSecret", fallback: initRes.string("client_secret", fallback: initRes.string("clientSecret")))
            )
            var piId = dataObj.string(
                "payment_intent_id",
                fallback: dataObj.string("paymentIntentId", fallback: initRes.string("payment_intent_id", fallback: initRes.string("paymentIntentId")))
            )
            if piId.isEmpty && !clientSecret.isEmpty {
                piId = DriverStripeService.extractPaymentIntentId(from: clientSecret)
            }
            let sessionId = dataObj.string("session_id", fallback: initRes.string("session_id"))
            let customerId = dataObj.string("customer_id", fallback: dataObj.string("customerId", fallback: initRes.string("customer_id")))
            let ephemeralKey = dataObj.string("ephemeral_key", fallback: dataObj.string("ephemeralKey", fallback: initRes.string("ephemeral_key")))
            let checkoutUrlStr = dataObj.string("checkout_url", fallback: dataObj.string("url", fallback: initRes.string("checkout_url")))

            self.pendingPaymentIntentId = piId
            self.pendingSessionId = sessionId

            // If backend already confirmed `card_direct` PaymentIntent synchronously without 3DS challenge (`verified == true` & `status == "succeeded"`):
            let backendVerified = (initRes.bool("verified") || dataObj.bool("verified"))
                && (initRes.string("status").lowercased() == "succeeded" || dataObj.string("status").lowercased() == "succeeded")
            if backendVerified {
                await refreshWalletAndStripeKey()
                self.isProcessing = false
                showCelebrationReceipt(amount: amt, methodLabel: "3DS Card (\(detectedCardBrand))", referenceId: piId.isEmpty ? "STRIPE-VERIFIED" : piId)
                return
            }

            // Step 3: Confirm `client_secret` in-app via Stripe SDK (`PaymentSheet` or `STPPaymentHandler.shared().confirmPayment` for 3DS2)
            if !clientSecret.isEmpty && resolvedPk.hasPrefix("pk_") {
                let outcome: DriverStripeConfirmationOutcome
                if preferPaymentSheet {
                    outcome = try await DriverStripeService.shared.presentPaymentSheet(
                        clientSecret: clientSecret,
                        publishableKey: resolvedPk,
                        customerId: customerId,
                        ephemeralKey: ephemeralKey
                    )
                } else {
                    outcome = try await DriverStripeService.shared.confirmPaymentIntentWith3DS(
                        clientSecret: clientSecret,
                        publishableKey: resolvedPk,
                        existingPaymentMethodId: createdPmId.isEmpty ? nil : createdPmId,
                        cardNumber: cardNumber,
                        expMonth: expMonth,
                        expYear: expYear,
                        cvc: cardCvc,
                        cardholderName: cardholderName
                    )
                }

                if outcome.succeeded {
                    if !outcome.paymentIntentId.isEmpty {
                        self.pendingPaymentIntentId = outcome.paymentIntentId
                    }
                    await finalizeServerVerification(callbackUrl: nil)
                    return
                }
            }

            // Step 4: Fallback to embedded `WKWebView` modal ONLY if server issued a hosted `checkout_url`
            if !checkoutUrlStr.isEmpty, let cUrl = URL(string: checkoutUrlStr) {
                self.isProcessing = false
                self.activeWebUrl = cUrl
                return
            }

            throw DriverApiError.message("Card payment gateway could not initialize a Stripe session. Please retry.", 503)
        } catch {
            self.errorMessage = error.localizedDescription
            self.isProcessing = false
        }
    }

    private func createBackendPaymentIntent(amount: Double, paymentMethodId: String) async throws -> DriverJSON {
        let methodTag = paymentMethodId.isEmpty ? "stripe" : "card_direct"
        switch purpose {
        case .walletTopUp:
            var body: [String: Any] = [
                "amount": amount,
                "currency": "AED",
                "payment_method": methodTag,
                "inline": true
            ]
            if !paymentMethodId.isEmpty {
                body["payment_method_id"] = paymentMethodId
            }
            if let primary = try? await DriverApiClient.shared.post("/account/wallet/topup", body: body) {
                return primary
            }
            return try await DriverApiClient.shared.post("/v1/wallet/topup", body: body)

        case .powerPass(let mult, _):
            var body: [String: Any] = [
                "quantity": mult,
                "multiplier": mult,
                "units": mult,
                "amount": amount,
                "payment_method": methodTag,
                "auto_topup": true
            ]
            if !paymentMethodId.isEmpty {
                body["payment_method_id"] = paymentMethodId
            }
            return try await DriverApiClient.shared.post("/v1/universal/rewards/purchase", body: body)

        case .performanceBonus:
            var body: [String: Any] = [
                "user_id": session.userId,
                "amount": amount,
                "payment_method": methodTag,
                "inline": true
            ]
            if !paymentMethodId.isEmpty {
                body["payment_method_id"] = paymentMethodId
            }
            return try await DriverApiClient.shared.post("/driver/performance-bonus/buy", body: body)

        case .custom(_, _, let endpoint, var payload):
            payload["amount"] = amount
            payload["payment_method"] = methodTag
            payload["inline"] = true
            if !paymentMethodId.isEmpty {
                payload["payment_method_id"] = paymentMethodId
            }
            return try await DriverApiClient.shared.post(endpoint, body: payload)
        }
    }

    private func finalizeServerVerification(callbackUrl: URL?) async {
        let amt = effectiveAmount
        self.activeWebUrl = nil
        self.isProcessing = true
        self.errorMessage = nil

        var piId = pendingPaymentIntentId
        var sessId = pendingSessionId
        if let cb = callbackUrl, let comps = URLComponents(url: cb, resolvingAgainstBaseURL: false) {
            for item in comps.queryItems ?? [] {
                if item.name == "payment_intent", let v = item.value, !v.isEmpty { piId = v }
                if item.name == "session_id", let v = item.value, !v.isEmpty { sessId = v }
            }
        }

        var verifyPayload: [String: Any] = ["amount": amt]
        if !piId.isEmpty { verifyPayload["payment_intent_id"] = piId }
        if !sessId.isEmpty { verifyPayload["session_id"] = sessId }

        do {
            switch purpose {
            case .walletTopUp:
                if (try? await DriverApiClient.shared.post("/account/wallet/topup/confirm", body: verifyPayload)) == nil {
                    _ = try await DriverApiClient.shared.post("/v1/wallet/topup/confirm", body: verifyPayload)
                }
            case .powerPass(let mult, _):
                verifyPayload["quantity"] = mult
                verifyPayload["multiplier"] = mult
                verifyPayload["units"] = mult
                _ = try await DriverApiClient.shared.post("/v1/universal/rewards/stripe-verify", body: verifyPayload)
            case .performanceBonus:
                verifyPayload["type"] = "performance_bonus"
                _ = try await DriverApiClient.shared.post("/v1/universal/rewards/stripe-verify", body: verifyPayload)
            case .custom(_, _, let endpoint, var payload):
                for (k, v) in verifyPayload { payload[k] = v }
                _ = try await DriverApiClient.shared.post(endpoint, body: payload)
            }

            await refreshWalletAndStripeKey()
            self.isProcessing = false
            showCelebrationReceipt(
                amount: amt,
                methodLabel: "Stripe 3DS Card",
                referenceId: !piId.isEmpty ? piId : (!sessId.isEmpty ? sessId : "CONFIRMED")
            )
        } catch {
            self.errorMessage = error.localizedDescription
            self.isProcessing = false
        }
    }

    private func showCelebrationReceipt(amount: Double, methodLabel: String, referenceId: String) {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        let fmt = DateFormatter()
        fmt.dateFormat = "dd MMM yyyy, hh:mm a"
        fmt.timeZone = TimeZone(identifier: "Asia/Dubai") ?? .current
        self.completedReceipt = DriverPaymentReceipt(
            title: purpose.title,
            amount: amount,
            methodLabel: methodLabel,
            referenceId: referenceId,
            timestamp: fmt.string(from: Date()),
            updatedWalletBalance: session.walletBalance
        )
    }

    private static func parseExpiryComponents(_ raw: String) -> (Int, Int) {
        let parts = raw.split(separator: "/")
        let m = parts.first.flatMap { Int($0) } ?? 0
        let y = parts.count >= 2 ? (Int(parts[1]) ?? 28) : 28
        return (m, y)
    }

    private static func formatCardNumber(_ raw: String) -> String {
        let digits = String(raw.filter { $0.isNumber }.prefix(16))
        var groups: [String] = []
        var idx = digits.startIndex
        while idx < digits.endIndex {
            let next = digits.index(idx, offsetBy: 4, limitedBy: digits.endIndex) ?? digits.endIndex
            groups.append(String(digits[idx..<next]))
            idx = next
        }
        return groups.joined(separator: " ")
    }

    private static func formatExpiry(_ raw: String) -> String {
        let digits = String(raw.filter { $0.isNumber }.prefix(4))
        if digits.count <= 2 { return digits }
        let m = digits.prefix(2)
        let y = digits.dropFirst(2)
        return "\(m)/\(y)"
    }
}

// MARK: - Native QR Code Generator Modal (`CIQRCodeGenerator`)
struct DriverQRCodeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let code: String
    let shareLink: String

    private var qrImage: UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        let target = shareLink.isEmpty ? "\(DriverConfig.webOrigin)/r/\(code)" : shareLink
        filter.message = Data(target.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let transformed = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgImg = context.createCGImage(transformed, from: transformed.extent) else { return nil }
        return UIImage(cgImage: cgImg)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Spacer()
                VStack(spacing: 14) {
                    if let qrImage {
                        Image(uiImage: qrImage)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 220, height: 220)
                            .padding(16)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 20))
                            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                    }

                    Text(code)
                        .font(.title2.bold())
                    Text(shareLink)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(24)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 24))
                .padding(.horizontal, 24)

                ShareLink(item: shareLink) {
                    Label("Share Partner Link", systemImage: "square.and.arrow.up")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(DriverPalette.navBlue)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                .padding(.horizontal, 24)

                Spacer()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Partner QR Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Universal Performance Bonus Card (`/driver/performance-bonus` fallback `/getPerformanceBonus`)
struct DriverPerformanceBonusCard: View {
    let contract: DriverJSON?
    let walletBalance: Double
    let isBuying: Bool
    let onBuyContract: () -> Void
    var onCheckoutWithCard: (() -> Void)? = nil

    var body: some View {
        let status = contract?.string("status").lowercased() ?? ""
        let isActive = status == "active"
        let invested = contract?.double("invested_amount", fallback: 100.0) ?? 100.0
        let target = contract?.double("target_withdrawal", fallback: 200.0) ?? 200.0
        let current = contract?.double("current_withdrawn", fallback: 0.0) ?? 0.0
        let progress = target > 0 ? min(1.0, max(0.0, current / target)) : 0.0

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("2x Performance Bonus Contract", systemImage: "flame.fill")
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)
                Spacer()
                Text(isActive ? "ACTIVE" : "AED 100 → AED 200")
                    .font(.caption2.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.white.opacity(0.20))
                    .clipShape(Capsule())
            }

            if isActive {
                Text("Committed: \(DriverMoney.format(invested)) · 200% Cap Target: \(DriverMoney.format(target))")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.9))

                ProgressView(value: progress)
                    .tint(DriverPalette.emerald)

                Text("Unlocked so far: \(DriverMoney.format(current)) / \(DriverMoney.format(target))")
                    .font(.caption2.bold())
                    .foregroundStyle(.white)
            } else {
                let appleIapSdkEnabled = false
                if appleIapSdkEnabled {
                    Text("Activate AED 100 performance contract to unlock a 2x AED 200 milestone bonus pool.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.88))

                    HStack(spacing: 8) {
                        Button {
                            if walletBalance >= 100.0 {
                                onBuyContract()
                            } else if let onCheckoutWithCard {
                                onCheckoutWithCard()
                            }
                        } label: {
                            Text(walletBalance >= 100.0 ? "Activate via Wallet (AED 100)" : "Activate via 3DS Card / Top-Up")
                                .font(.caption.bold())
                                .foregroundStyle(DriverPalette.inkDark)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(Color.white)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .disabled(isBuying)
                    }
                } else {
                    Text("Track your assigned Lipslay fleet performance milestones and shift bonus targets here.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.88))
                }
            }
        }
        .padding(16)
        .background(DriverPalette.navyGradient)
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

// MARK: - Full Power Pass (`Influencer Plans` vs `Affiliate` Sub-Tabs + Milestones + Promo Wallet & 48h Escrow)
typealias DriverRewardsView = DriverPowerPassAndAffiliateView

struct DriverPowerPassAndAffiliateView: View {
    @EnvironmentObject private var session: DriverSessionStore

    @State private var selectedSectionTab: Int = 0 // 0 = Influencer Plans, 1 = Affiliate
    @State private var isLoading: Bool = true
    @State private var selectedMultiplier: Int = 1 // 1x, 2x, 5x, 10x
    @State private var activePoolInvested: Double = 0.0
    @State private var activePoolCap: Double = 0.0
    @State private var activePoolUnlocked: Double = 0.0
    @State private var claimableBalance: Double = 0.0
    @State private var promoWalletBalance: Double = 0.0
    @State private var pendingEscrowBalance: Double = 0.0
    @State private var autoCompound: Bool = false

    // Affiliate & Quests
    @State private var vanityCode: String = ""
    @State private var referralLink: String = ""
    @State private var customCodeInput: String = ""
    @State private var totalReferrals: Int = 0
    @State private var totalAffiliateEarned: Double = 0.0
    @State private var quests: [DriverJSON] = []
    @State private var poolLedger: [DriverJSON] = []
    @State private var referralLedger: [DriverJSON] = []
    @State private var selectedLedgerTab: Int = 0

    // Modals & Alerts
    @State private var activeCheckoutPurpose: DriverCheckoutPurpose?
    @State private var showQrSheet: Bool = false
    @State private var showClaimSheet: Bool = false
    @State private var claimAmountText: String = ""
    @State private var claimMethod: String = "wallet"
    @State private var claimDestination: String = ""
    @State private var isClaiming: Bool = false
    @State private var claimErrorMessage: String?
    @State private var bannerMessage: String?
    @State private var bannerIsError: Bool = false

    private let multipliers = [1, 2, 5, 10]
    private let appleIapSdkEnabled = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                // Sub-tabs: Influencer Plans vs Affiliate (`LOCK-163`)
                Picker("Rewards Hub Mode", selection: $selectedSectionTab) {
                    Text("Influencer Plans").tag(0)
                    Text("Affiliate & Referrals").tag(1)
                }
                .pickerStyle(.segmented)

                if let bannerMessage {
                    HStack {
                        Image(systemName: bannerIsError ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                            .foregroundStyle(bannerIsError ? DriverPalette.danger : DriverPalette.emerald)
                        Text(bannerMessage)
                            .font(.caption.bold())
                        Spacer()
                        Button("Dismiss") {
                            self.bannerMessage = nil
                            self.bannerIsError = false
                        }
                            .font(.caption2)
                    }
                    .padding(12)
                    .background((bannerIsError ? DriverPalette.danger : DriverPalette.emerald).opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                // Promo Wallet & 48h Pending Escrow Summary Strip (`LOCK-163`)
                promoAndEscrowStrip

                if selectedSectionTab == 0 {
                    // 1. Power Pass 200% Pool Cap Card
                    powerPassHeroCard

                    // 2. 4-Tier Influencer Quests
                    influencerQuestsSection

                    // 3. Pool Ledger
                    ledgersSection
                } else {
                    // 1. Affiliate Vanity Code + QR + Share Card
                    affiliateShareCard

                    // 2. Milestones Card (`5 = AED 50`, `10 = Free Pass`)
                    milestonesCard

                    // 3. Referral Ledger
                    ledgersSection
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Power Pass & Affiliate")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: selectedSectionTab) { _, tab in
            selectedLedgerTab = tab
        }
        .sheet(item: $activeCheckoutPurpose) { purpose in
            DriverUniversalCheckoutSheet(purpose: purpose) {
                bannerIsError = false
                bannerMessage = "Power Pass / Wallet updated!"
                Task { await loadDashboard() }
            }
            .environmentObject(DriverSessionStore.shared)
            .environment(DriverAuthStore.shared)
        }
        .sheet(isPresented: $showQrSheet) {
            let code = resolvedVanityCode
            DriverQRCodeSheet(
                code: code,
                shareLink: referralLink.isEmpty ? "\(DriverConfig.webOrigin)/r/\(code)" : referralLink
            )
        }
        .sheet(isPresented: $showClaimSheet) {
            claimPayoutSheet
        }
        .task {
            await loadDashboard()
        }
        .refreshable {
            await loadDashboard()
        }
    }

    private var resolvedVanityCode: String {
        if !vanityCode.isEmpty { return vanityCode }
        if !session.affiliateCode.isEmpty { return session.affiliateCode }
        return "DRIVER-\(max(1, session.userId))"
    }

    private var promoAndEscrowStrip: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.caption2.bold())
                        .foregroundStyle(DriverPalette.gold)
                    Text("Promo Wallet")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                Text(DriverMoney.format(promoWalletBalance))
                    .font(.subheadline.weight(.heavy))
                    .foregroundStyle(.primary)
                Text("Campaign & pass credits")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Image(systemName: "clock.badge.checkmark.fill")
                        .font(.caption2.bold())
                        .foregroundStyle(DriverPalette.amber)
                    Text("48h Pending Escrow")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                Text(DriverMoney.format(pendingEscrowBalance))
                    .font(.subheadline.weight(.heavy))
                    .foregroundStyle(DriverPalette.amber)
                Text("Releases to claimable after 48h")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }

    private var milestonesCard: some View {
        let progress5 = min(1.0, Double(totalReferrals) / 5.0)
        let progress10 = min(1.0, Double(totalReferrals) / 10.0)
        let unlocked5 = totalReferrals >= 5
        let unlocked10 = totalReferrals >= 10

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Referral Milestones", systemImage: "flag.checkered.2.crossed")
                    .font(.subheadline.bold())
                Spacer()
                Text("\(totalReferrals) Verified")
                    .font(.caption.bold())
                    .foregroundStyle(DriverPalette.navBlue)
            }

            // Milestone 1: 5 = AED 50
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("🎯 5 Referrals = AED 50 Cash Bonus")
                        .font(.caption.bold())
                    Spacer()
                    Text(unlocked5 ? "✓ UNLOCKED" : "\(min(totalReferrals, 5))/5")
                        .font(.caption2.bold())
                        .foregroundStyle(unlocked5 ? DriverPalette.emerald : DriverPalette.coral)
                }
                ProgressView(value: progress5)
                    .tint(unlocked5 ? DriverPalette.emerald : DriverPalette.coral)
            }
            .padding(10)
            .background(Color(.tertiarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 10))

            // Milestone 2: 10 = Free Power Pass
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("⚡ 10 Referrals = Free Power Pass (AED 200 Pool)")
                        .font(.caption.bold())
                    Spacer()
                    Text(unlocked10 ? "✓ FREE PASS EARNED" : "\(min(totalReferrals, 10))/10")
                        .font(.caption2.bold())
                        .foregroundStyle(unlocked10 ? DriverPalette.emerald : DriverPalette.navBlue)
                }
                ProgressView(value: progress10)
                    .tint(unlocked10 ? DriverPalette.emerald : DriverPalette.navBlue)
            }
            .padding(10)
            .background(Color(.tertiarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var powerPassHeroCard: some View {
        let baseCost = Double(selectedMultiplier * 100)
        let poolCap = Double(selectedMultiplier * 200)
        let progress = activePoolCap > 0 ? min(1.0, max(0.0, activePoolUnlocked / activePoolCap)) : 0.0

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Power Pass · 200% Pool Cap", systemImage: "bolt.shield.fill")
                    .font(.headline.bold())
                    .foregroundStyle(.white)
                Spacer()
                Text("2X POOL")
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(DriverPalette.inkDark)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(DriverPalette.gold)
                    .clipShape(Capsule())
            }

            Text(appleIapSdkEnabled
                 ? "Select an Influencer Power Pass plan (`1x`–`10x`). Every AED 100 unlocks up to AED 200 (200% pool cap) from daily Lipslay UAE platform volume."
                 : "Track your active Fleet Tier, pool milestone progress, and claim unlocked referral rewards.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.86))

            if appleIapSdkEnabled {
                // 1x / 2x / 5x / 10x Pills
                HStack(spacing: 8) {
                    ForEach(multipliers, id: \.self) { m in
                        let active = selectedMultiplier == m
                        Button {
                            selectedMultiplier = m
                        } label: {
                            VStack(spacing: 2) {
                                Text("\(m)x")
                                    .font(.subheadline.weight(.heavy))
                                Text("AED \(m * 100)")
                                    .font(.system(size: 9.5, weight: .semibold))
                            }
                            .foregroundStyle(active ? DriverPalette.inkDark : .white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(active ? DriverPalette.gold : Color.white.opacity(0.14))
                            .clipShape(RoundedRectangle(cornerRadius: 11))
                        }
                    }
                }
            }

            if activePoolCap > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Active Pool Progress")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                        Spacer()
                        Text("\(DriverMoney.format(activePoolUnlocked)) / \(DriverMoney.format(activePoolCap))")
                            .font(.caption.bold())
                            .foregroundStyle(DriverPalette.gold)
                    }
                    ProgressView(value: progress)
                        .tint(DriverPalette.emerald)
                }
                .padding(10)
                .background(Color.white.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            if appleIapSdkEnabled {
                // Auto-Compound Toggle
                Toggle(isOn: Binding(
                    get: { autoCompound },
                    set: { want in toggleAutoCompound(want) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-Compound Daily Pool")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                        Text("Automatically roll unlocked pool rewards into next 2x cycle")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }
                .tint(DriverPalette.emerald)
            }

            HStack(spacing: 10) {
                if appleIapSdkEnabled {
                    Button {
                        activeCheckoutPurpose = .powerPass(multiplier: selectedMultiplier, amount: baseCost)
                    } label: {
                        Text("Activate \(selectedMultiplier)x (\(DriverMoney.format(baseCost)) → \(DriverMoney.format(poolCap)))")
                            .font(.caption.bold())
                            .foregroundStyle(DriverPalette.inkDark)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }

                Button {
                    claimErrorMessage = nil
                    claimAmountText = claimableBalance > 0 ? String(format: "%.2f", claimableBalance) : ""
                    showClaimSheet = true
                } label: {
                    Text("Claim (\(DriverMoney.format(claimableBalance)))")
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .frame(maxWidth: appleIapSdkEnabled ? nil : .infinity)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(DriverPalette.emerald)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
        }
        .padding(18)
        .background(DriverPalette.navyGradient)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var affiliateShareCard: some View {
        let code = resolvedVanityCode
        let link = referralLink.isEmpty ? "\(DriverConfig.webOrigin)/r/\(code)" : referralLink

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Affiliate & Partner Code", systemImage: "qrcode.viewfinder")
                    .font(.subheadline.bold())
                Spacer()
                Text("\(totalReferrals) Referrals · \(DriverMoney.format(totalAffiliateEarned))")
                    .font(.caption.bold())
                    .foregroundStyle(DriverPalette.emerald)
            }

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(code)
                        .font(.title3.weight(.heavy))
                    Text(link)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()

                Button {
                    UIPasteboard.general.string = link
                    bannerMessage = "Affiliate link copied!"
                } label: {
                    Image(systemName: "doc.on.doc.fill")
                        .font(.subheadline.bold())
                        .foregroundStyle(DriverPalette.navBlue)
                        .frame(width: 38, height: 38)
                        .background(DriverPalette.navBlue.opacity(0.12))
                        .clipShape(Circle())
                }

                Button {
                    showQrSheet = true
                } label: {
                    Image(systemName: "qrcode")
                        .font(.subheadline.bold())
                        .foregroundStyle(DriverPalette.gold)
                        .frame(width: 38, height: 38)
                        .background(DriverPalette.gold.opacity(0.28))
                        .clipShape(Circle())
                }

                ShareLink(item: link) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(DriverPalette.navBlue)
                        .clipShape(Circle())
                }
            }
            .padding(12)
            .background(Color(.tertiarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12))

            HStack(spacing: 8) {
                TextField("Custom Vanity Code (e.g. CAPTAINUAE)", text: $customCodeInput)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(.caption)
                    .padding(10)
                    .background(Color(.tertiarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                Button {
                    claimCustomVanityCode()
                } label: {
                    Text("Save Code")
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(customCodeInput.trimmingCharacters(in: .whitespaces).isEmpty ? Color.gray : DriverPalette.navBlue)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .disabled(customCodeInput.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            Button {
                claimErrorMessage = nil
                claimAmountText = claimableBalance > 0 ? String(format: "%.2f", claimableBalance) : ""
                showClaimSheet = true
            } label: {
                HStack {
                    Image(systemName: "arrow.down.to.line.circle.fill")
                    Text("Claim Unlocked Affiliate & Pool Rewards (\(DriverMoney.format(claimableBalance)))")
                        .font(.caption.bold())
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(DriverPalette.emerald)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var influencerQuestsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("4-Tier Influencer Quests", systemImage: "trophy.fill")
                .font(.subheadline.bold())

            if !quests.isEmpty {
                ForEach(Array(quests.enumerated()), id: \.offset) { idx, q in
                    let target = max(1, q.int("target", fallback: (idx + 1) * 10))
                    let current = q.int("progress", fallback: totalReferrals)
                    let reward = q.double("reward", fallback: Double((idx + 1) * 100))
                    questRow(
                        badge: ["🥉", "🥈", "🥇", "👑"][idx % 4],
                        title: q.string("title", fallback: "Tier \(idx + 1) Quest"),
                        current: current,
                        target: target,
                        rewardAed: reward
                    )
                }
            } else {
                Text("No fleet tier milestones are active right now. Check back after completing more trips or referrals.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private func questRow(badge: String, title: String, current: Int, target: Int, rewardAed: Double) -> some View {
        let ratio = min(1.0, Double(current) / Double(max(1, target)))
        let unlocked = current >= target
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(badge) \(title)")
                    .font(.caption.bold())
                Spacer()
                Text(unlocked ? "✓ UNLOCKED (\(DriverMoney.format(rewardAed)))" : "+\(DriverMoney.format(rewardAed))")
                    .font(.caption2.bold())
                    .foregroundStyle(unlocked ? DriverPalette.emerald : DriverPalette.navBlue)
            }
            ProgressView(value: ratio)
                .tint(unlocked ? DriverPalette.emerald : DriverPalette.coral)
            Text("\(min(current, target)) / \(target) verified referrals")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .background(Color(.tertiarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var ledgersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Ledger", selection: $selectedLedgerTab) {
                Text("Pool Ledger (\(poolLedger.count))").tag(0)
                Text("Referrals (\(referralLedger.count))").tag(1)
            }
            .pickerStyle(.segmented)

            let rows = selectedLedgerTab == 0 ? poolLedger : referralLedger
            if rows.isEmpty {
                Text(selectedLedgerTab == 0
                     ? "No Power Pass pool distributions recorded yet."
                     : "Share your partner QR or vanity code to start earning referral credits.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ForEach(driverStableRows(rows) { row in
                    let rid = row.int("id")
                    return rid > 0 ? "\(selectedLedgerTab)_\(rid)" : "\(selectedLedgerTab)_\(row.string("created_at", fallback: row.string("date")))_\(row.string("title"))_\(row.double("amount"))"
                }) { item in
                    let row = item.element
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.string("title", fallback: row.string("type", fallback: "Reward Credit")))
                                .font(.caption.bold())
                            Text(String(row.string("created_at", fallback: row.string("date")).prefix(16)))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("+" + DriverMoney.format(row.double("amount")))
                            .font(.caption.bold())
                            .foregroundStyle(DriverPalette.emerald)
                    }
                    .padding(.vertical, 4)
                    Divider()
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }

    private var claimPayoutSheet: some View {
        NavigationStack {
            Form {
                Section("Claim Unlocked Rewards") {
                    LabeledContent("Claimable Balance", value: DriverMoney.format(claimableBalance))
                    TextField("Amount to Claim (AED)", text: $claimAmountText)
                        .keyboardType(.decimalPad)
                    Picker("Destination", selection: $claimMethod) {
                        Text("Instant Lipslay Wallet").tag("wallet")
                        Text("UAE Bank IBAN").tag("bank")
                        Text("Fleet Cash Payout").tag("cash")
                    }
                    if claimMethod == "bank" {
                        TextField("AE... IBAN & Account Holder Name", text: $claimDestination)
                    }
                    if let claimErrorMessage {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(DriverPalette.danger)
                            Text(claimErrorMessage)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(DriverPalette.danger)
                        }
                    }
                }
                Section {
                    DriverPrimaryButton(
                        title: isClaiming ? "Submitting..." : "Claim Payout Now",
                        icon: "arrow.down.to.line.circle.fill",
                        isLoading: isClaiming,
                        disabled: (Double(claimAmountText) ?? 0) <= 0,
                        useNavy: true
                    ) {
                        submitClaim()
                    }
                }
            }
            .navigationTitle("Claim Rewards")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        claimErrorMessage = nil
                        showClaimSheet = false
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func loadDashboard() async {
        isLoading = true
        if let dash = try? await DriverApiClient.shared.get("/v1/universal/rewards/dashboard") {
            _ = DriverStripeService.shared.extractPublishableKey(from: dash)
            let d = dash.object("data") ?? dash
            let code = d.string("vanity_code", fallback: d.string("affiliate_code", fallback: session.affiliateCode))
            let link = d.string("affiliate_link", fallback: "\(DriverConfig.webOrigin)/r/\(code.isEmpty ? "DRIVER-\(session.userId)" : code)")
            await MainActor.run {
                if !code.isEmpty {
                    self.vanityCode = code
                    session.affiliateCode = code
                }
                self.referralLink = link
                session.affiliateLink = link
                session.persistProfileFields()

                self.activePoolInvested = d.double("pool_invested", fallback: d.object("power_pass")?.double("invested") ?? 0)
                self.activePoolCap = d.double("pool_cap", fallback: d.object("power_pass")?.double("cap") ?? (self.activePoolInvested * 2))
                self.activePoolUnlocked = d.double("pool_unlocked", fallback: d.object("power_pass")?.double("unlocked") ?? 0)
                self.claimableBalance = d.double("claimable_balance", fallback: d.double("available_rewards"))
                self.promoWalletBalance = d.double("promo_wallet_balance", fallback: d.double("promo_balance", fallback: d.object("wallets")?.double("promo") ?? 0))
                self.pendingEscrowBalance = d.double("pending_escrow_balance", fallback: d.double("escrow_48h", fallback: d.double("pending_balance", fallback: d.object("wallets")?.double("escrow") ?? 0)))
                self.autoCompound = d.bool("auto_compound")
                self.totalReferrals = d.int("referrals_count", fallback: d.int("total_referrals"))
                self.totalAffiliateEarned = d.double("affiliate_earned", fallback: d.double("total_earned"))
                self.quests = d.array("quests")
                self.poolLedger = d.array("pool_ledger").isEmpty ? d.array("ledger") : d.array("pool_ledger")
                self.referralLedger = d.array("referral_ledger").isEmpty ? d.array("referrals") : d.array("referral_ledger")
            }
        } else if let fallback = try? await DriverApiClient.shared.get("/v1/universal/growth/stats") {
            await MainActor.run {
                let code = fallback.string("vanity_code", fallback: "DRIVER-\(session.userId)")
                self.vanityCode = code
                self.referralLink = "\(DriverConfig.webOrigin)/r/\(code)"
                self.totalReferrals = fallback.int("referrals_count")
                self.totalAffiliateEarned = fallback.double("total_earned")
            }
        }
        await MainActor.run { isLoading = false }
    }

    private func toggleAutoCompound(_ want: Bool) {
        let prev = autoCompound
        autoCompound = want
        Task {
            do {
                _ = try await DriverApiClient.shared.post("/v1/universal/rewards/auto-compound", body: [
                    "enabled": want,
                    "auto_compound": want
                ])
            } catch {
                await MainActor.run {
                    self.autoCompound = prev
                }
            }
        }
    }

    private func claimCustomVanityCode() {
        let code = customCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !code.isEmpty else { return }
        bannerMessage = nil
        bannerIsError = false
        Task {
            do {
                let res = try await DriverApiClient.shared.post("/v1/universal/growth/vanity-code", body: ["code": code])
                let okFlag = (res.raw["status"] as? Bool != false) && (res.raw["ok"] as? Bool != false) && res.raw["errors"] == nil && res.raw["error"] == nil
                guard okFlag else {
                    throw DriverApiError.message(res.string("message", fallback: res.string("error", fallback: "Could not claim vanity code.")), 422)
                }
                let resolved = res.string("vanity_code", fallback: code)
                await MainActor.run {
                    applyUpdatedCode(resolved)
                }
            } catch {
                await MainActor.run {
                    self.bannerIsError = true
                    self.bannerMessage = error.localizedDescription
                }
            }
        }
    }

    private func applyUpdatedCode(_ code: String) {
        self.vanityCode = code
        self.referralLink = "\(DriverConfig.webOrigin)/r/\(code)"
        self.customCodeInput = ""
        self.bannerIsError = false
        self.bannerMessage = "Vanity code \(code) saved!"
        session.affiliateCode = code
        session.affiliateLink = self.referralLink
        session.persistProfileFields()
    }

    private func submitClaim() {
        let amt = Double(claimAmountText) ?? 0
        guard amt > 0 else { return }
        isClaiming = true
        claimErrorMessage = nil
        Task {
            do {
                _ = try await DriverApiClient.shared.post("/v1/universal/rewards/claim", body: [
                    "amount": amt,
                    "payout_method": claimMethod,
                    "destination": claimDestination.trimmingCharacters(in: .whitespacesAndNewlines)
                ])
                await MainActor.run {
                    self.isClaiming = false
                    self.claimErrorMessage = nil
                    self.showClaimSheet = false
                    self.bannerMessage = "Claim for \(DriverMoney.format(amt)) submitted!"
                }
                await loadDashboard()
            } catch {
                await MainActor.run {
                    self.isClaiming = false
                    self.claimErrorMessage = error.localizedDescription
                    self.showClaimSheet = true
                }
            }
        }
    }
}
