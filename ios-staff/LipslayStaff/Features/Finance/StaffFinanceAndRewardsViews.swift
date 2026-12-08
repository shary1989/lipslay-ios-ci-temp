import SwiftUI
import WebKit
import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

// MARK: - 1. Checkout Purpose & Stripe Hosted WebView Fallback (`LOCK-163`)

enum StaffCheckoutPurpose {
    case walletTopUp
    case powerPass(multiplier: Int, packageCode: String, autoCompound: Bool)
    case performanceBonus(payload: [String: Any])
    case growAction(endpoint: String, payload: [String: Any])
}

typealias StaffUnifiedCardCheckoutSheet = StaffUniversalCheckoutSheet
typealias StaffUniversalStripeCheckoutSheet = StaffUniversalCheckoutSheet

struct StaffStripe3DSWebSheet: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL
    let title: String
    let onRedirectResult: (_ succeeded: Bool, _ paymentIntentId: String, _ sessionId: String) -> Void

    @State private var isLoadingPage = true

    var body: some View {
        NavigationStack {
            ZStack {
                StaffStripeWebRepresentable(
                    url: url,
                    isLoading: $isLoadingPage,
                    onInterceptCompletion: { ok, pi, sid in
                        onRedirectResult(ok, pi, sid)
                        dismiss()
                    }
                )
                .ignoresSafeArea(edges: .bottom)

                if isLoadingPage {
                    ProgressView("Securing payment with Stripe 3DS...")
                        .padding(18)
                        .background(StaffTheme.surface.opacity(0.95))
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") {
                        onRedirectResult(false, "", "")
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct StaffStripeWebRepresentable: UIViewRepresentable {
    let url: URL
    @Binding var isLoading: Bool
    let onInterceptCompletion: (Bool, String, String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let parent: StaffStripeWebRepresentable
        private var didFinishFlow = false

        init(parent: StaffStripeWebRepresentable) {
            self.parent = parent
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            DispatchQueue.main.async { self.parent.isLoading = true }
            checkURL(webView.url)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async { self.parent.isLoading = false }
            checkURL(webView.url)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if let navURL = navigationAction.request.url, checkURL(navURL) {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        @discardableResult
        private func checkURL(_ candidate: URL?) -> Bool {
            guard !didFinishFlow, let u = candidate else { return false }
            let absStr = u.absoluteString.lowercased()
            let comps = URLComponents(url: u, resolvingAgainstBaseURL: false)
            let items = comps?.queryItems ?? []
            func q(_ name: String) -> String {
                items.first(where: { $0.name.lowercased() == name.lowercased() })?.value ?? ""
            }

            let pi = q("payment_intent")
            let sid = q("session_id")
            let stripeStatus = q("stripe_status").lowercased()
            let redirectStatus = q("redirect_status").lowercased()

            if stripeStatus == "success" || redirectStatus == "succeeded" || absStr.contains("stripe_status=success") || absStr.contains("payment-success") {
                didFinishFlow = true
                DispatchQueue.main.async {
                    self.parent.onInterceptCompletion(true, pi, sid)
                }
                return true
            }
            if stripeStatus == "cancel" || stripeStatus == "failed" || redirectStatus == "failed" || absStr.contains("stripe_status=cancel") {
                didFinishFlow = true
                DispatchQueue.main.async {
                    self.parent.onInterceptCompletion(false, pi, sid)
                }
                return true
            }
            return false
        }
    }
}

// MARK: - 2. Universal Real-Time Stripe + Lipslay Wallet Checkout Sheet (`LOCK-163`)

struct StaffUniversalCheckoutSheet: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    var subtitle: String = "Instant UAE Dirham (AED) settlement"
    let amountAED: Double
    let purpose: StaffCheckoutPurpose
    var allowWalletPayment: Bool = true
    let onCompleted: ([String: Any]) -> Void

    private static let topUpPresets: [Double] = [50, 100, 250, 500, 1000, 2500]

    @State private var selectedAmountAED: Double = 100
    @State private var customAmountText: String = ""
    @State private var walletBalance: Double = 0.0
    @State private var isLoadingWallet = true
    @State private var selectedMethod: String = "card" // "wallet" or "card"

    // Real-Time Inline Card Form (`LOCK-163`)
    @State private var cardHolderName = ""
    @State private var cardNumber = ""
    @State private var expiryMMYY = ""
    @State private var cvc = ""

    // Processing, 3DS & Celebration Receipt State
    @State private var isProcessing = false
    @State private var errorMessage: String?
    @State private var pendingPaymentIntentId = ""
    @State private var pendingSessionId = ""
    @State private var hostedCheckoutURL: URL?
    @State private var celebrationReceipt: (reference: String, methodLabel: String, paidAED: Double, resultPayload: [String: Any])?

    private var isTopUpPurpose: Bool {
        if case .walletTopUp = purpose { return true }
        return false
    }

    private var effectiveAmountAED: Double {
        if isTopUpPurpose {
            if let custom = Double(customAmountText.trimmingCharacters(in: .whitespacesAndNewlines)), custom >= 10 {
                return min(50_000, custom)
            }
            return max(10, min(50_000, selectedAmountAED))
        }
        return max(1, amountAED)
    }

    private var canUseWallet: Bool {
        allowWalletPayment && !isTopUpPurpose && walletBalance >= effectiveAmountAED && effectiveAmountAED > 0
    }

    private var cleanCardDigits: String {
        cardNumber.filter(\.isNumber)
    }

    private var hasInlineCardEntered: Bool {
        !cleanCardDigits.isEmpty || !expiryMMYY.isEmpty || !cvc.isEmpty
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        summaryHeaderCard

                        if isTopUpPurpose {
                            topUpAmountSelectorCard
                        }

                        if let err = errorMessage {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.white)
                                Text(err)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(StaffPalette.danger.opacity(0.92))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }

                        paymentMethodSelectorSection

                        if selectedMethod == "card" {
                            inlineRealTimeCardFormSection
                        }

                        StaffPrimaryButton(
                            title: primaryButtonTitle,
                            icon: selectedMethod == "wallet" ? "checkmark.seal.fill" : "lock.fill",
                            busy: isProcessing
                        ) {
                            Task { await executeCheckout(forceStripeSheet: false) }
                        }

                        if selectedMethod == "card" && hasInlineCardEntered {
                            Button {
                                Task { await executeCheckout(forceStripeSheet: true) }
                            } label: {
                                Label("Or Open Stripe Secure Payment Sheet", systemImage: "rectangle.portrait.on.rectangle.portrait.angled.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(StaffTheme.gold)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(StaffTheme.surface)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(StaffTheme.gold.opacity(0.45), lineWidth: 1))
                            }
                            .disabled(isProcessing)
                        }
                    }
                    .padding(16)
                }

                if let receipt = celebrationReceipt {
                    paymentCelebrationOverlay(receipt)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationTitle("Secure Checkout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if celebrationReceipt == nil {
                        Button("Close") { dismiss() }
                    }
                }
            }
            .sheet(isPresented: Binding(
                get: { hostedCheckoutURL != nil },
                set: { if !$0 { hostedCheckoutURL = nil } }
            )) {
                if let url = hostedCheckoutURL {
                    StaffStripe3DSWebSheet(url: url, title: "Stripe Checkout") { ok, piFromRedirect, sidFromRedirect in
                        hostedCheckoutURL = nil
                        if ok {
                            let finalPi = !piFromRedirect.isEmpty ? piFromRedirect : pendingPaymentIntentId
                            let finalSid = !sidFromRedirect.isEmpty ? sidFromRedirect : pendingSessionId
                            Task {
                                await finalizeVerifiedStripePayment(
                                    paymentIntentId: finalPi,
                                    sessionId: finalSid,
                                    methodLabel: "Stripe 3DS Hosted"
                                )
                            }
                        } else {
                            isProcessing = false
                            errorMessage = "Card verification was cancelled or declined."
                        }
                    }
                }
            }
            .onAppear {
                selectedAmountAED = max(10, amountAED)
            }
            .task {
                await refreshWalletBalance()
            }
        }
    }

    private var primaryButtonTitle: String {
        if selectedMethod == "wallet" {
            return String(format: "Pay AED %.2f from Lipslay Wallet", effectiveAmountAED)
        }
        if hasInlineCardEntered {
            return String(format: "Pay AED %.2f (3DS Encrypted)", effectiveAmountAED)
        }
        return String(format: "Continue to Stripe Sheet • AED %.2f", effectiveAmountAED)
    }

    private var summaryHeaderCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("LIPSLAY REAL-TIME BILLING")
                    .font(.system(size: 10, weight: .heavy))
                    .tracking(1.1)
                    .foregroundStyle(StaffTheme.gold)
                Spacer()
                Text("🔒 3DS Encrypted")
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(StaffTheme.emerald)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(StaffTheme.emerald.opacity(0.15))
                    .clipShape(Capsule())
            }
            Text(title)
                .font(.title3.weight(.heavy))
                .foregroundStyle(StaffTheme.ink)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(StaffTheme.textMuted)
            Divider().background(StaffTheme.border)
            HStack {
                Text("Total Payable")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(StaffTheme.textMuted)
                Spacer()
                Text(String(format: "AED %.2f", effectiveAmountAED))
                    .font(.title2.weight(.black))
                    .foregroundStyle(StaffTheme.gold)
            }
        }
        .padding(16)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))
    }

    private var topUpAmountSelectorCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Select Top-Up Amount")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(StaffTheme.ink)
                Spacer()
                Text("AED 10 – 50,000")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(StaffTheme.gold)
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(Self.topUpPresets, id: \.self) { preset in
                    let isSelected = customAmountText.isEmpty && abs(selectedAmountAED - preset) < 0.01
                    Button {
                        customAmountText = ""
                        selectedAmountAED = preset
                    } label: {
                        Text("AED \(Int(preset))")
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(isSelected ? .black : StaffTheme.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(isSelected ? StaffTheme.gold : StaffTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }

            TextField("Custom Amount in AED (10 – 50,000)", text: $customAmountText)
                .keyboardType(.decimalPad)
                .font(.subheadline)
                .padding(12)
                .background(StaffTheme.surfaceElevated)
                .foregroundStyle(StaffTheme.ink)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .padding(16)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))
    }

    private var paymentMethodSelectorSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Payment Method")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(StaffTheme.ink)

            if allowWalletPayment && !isTopUpPurpose {
                Button {
                    if canUseWallet {
                        selectedMethod = "wallet"
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "wallet.pass.fill")
                            .font(.title3)
                            .foregroundStyle(canUseWallet ? StaffTheme.emerald : StaffTheme.textMuted)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Lipslay Specialist Wallet")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(StaffTheme.ink)
                            if isLoadingWallet {
                                Text("Checking live wallet balance...")
                                    .font(.caption2)
                                    .foregroundStyle(StaffTheme.textMuted)
                            } else {
                                Text(String(format: "Available: AED %.2f%@", walletBalance, canUseWallet ? "" : " (Insufficient — pay by Card)"))
                                    .font(.caption2)
                                    .foregroundStyle(canUseWallet ? StaffTheme.emerald : StaffTheme.amber)
                            }
                        }
                        Spacer()
                        Image(systemName: selectedMethod == "wallet" ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selectedMethod == "wallet" ? StaffTheme.emerald : StaffTheme.textMuted)
                    }
                    .padding(14)
                    .background(selectedMethod == "wallet" ? StaffTheme.emerald.opacity(0.14) : StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(selectedMethod == "wallet" ? StaffTheme.emerald : StaffTheme.border, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }

            Button {
                selectedMethod = "card"
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "creditcard.and.123")
                        .font(.title3)
                        .foregroundStyle(StaffTheme.gold)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Debit / Credit Card (Visa, Mastercard, Amex)")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Text("🔒 3DS Encrypted via Official Stripe SDK")
                            .font(.caption2)
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                    Spacer()
                    Image(systemName: selectedMethod == "card" ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selectedMethod == "card" ? StaffTheme.gold : StaffTheme.textMuted)
                }
                .padding(14)
                .background(selectedMethod == "card" ? StaffTheme.gold.opacity(0.12) : StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(selectedMethod == "card" ? StaffTheme.gold : StaffTheme.border, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
        }
    }

    private var inlineRealTimeCardFormSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Card Details", systemImage: "creditcard.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(StaffTheme.gold)
                Spacer()
                Text(cleanCardDigits.isEmpty ? "🔒 3DS Encrypted" : "\(StaffStripeService.detectCardBrand(cleanCardDigits)) • 🔒 3DS")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(StaffTheme.emerald)
            }

            TextField("Cardholder Name", text: $cardHolderName)
                .textContentType(.name)
                .padding(12)
                .background(StaffTheme.surfaceElevated)
                .foregroundStyle(StaffTheme.ink)
                .clipShape(RoundedRectangle(cornerRadius: 12))

            TextField("Card Number (16 digits)", text: $cardNumber)
                .keyboardType(.numberPad)
                .textContentType(.creditCardNumber)
                .onChange(of: cardNumber) { _, val in
                    let digits = String(val.filter(\.isNumber).prefix(16))
                    cardNumber = stride(from: 0, to: digits.count, by: 4).map { idx -> String in
                        let start = digits.index(digits.startIndex, offsetBy: idx)
                        let end = digits.index(start, offsetBy: min(4, digits.count - idx))
                        return String(digits[start..<end])
                    }.joined(separator: " ")
                }
                .padding(12)
                .background(StaffTheme.surfaceElevated)
                .foregroundStyle(StaffTheme.ink)
                .clipShape(RoundedRectangle(cornerRadius: 12))

            HStack(spacing: 12) {
                TextField("MM/YY", text: $expiryMMYY)
                    .keyboardType(.numberPad)
                    .onChange(of: expiryMMYY) { _, val in
                        let digits = String(val.filter(\.isNumber).prefix(4))
                        if digits.count > 2 {
                            expiryMMYY = "\(digits.prefix(2))/\(digits.dropFirst(2))"
                        } else {
                            expiryMMYY = digits
                        }
                    }
                    .padding(12)
                    .background(StaffTheme.surfaceElevated)
                    .foregroundStyle(StaffTheme.ink)
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                SecureField("CVC / CVV", text: $cvc)
                    .keyboardType(.numberPad)
                    .onChange(of: cvc) { _, val in
                        cvc = String(val.filter(\.isNumber).prefix(4))
                    }
                    .padding(12)
                    .background(StaffTheme.surfaceElevated)
                    .foregroundStyle(StaffTheme.ink)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            Text("Leave card fields empty to launch Stripe Payment Sheet, or enter your card above for instant in-app 3D-Secure confirmation.")
                .font(.system(size: 10.5))
                .foregroundStyle(StaffTheme.textMuted)
        }
        .padding(16)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))
    }

    private func paymentCelebrationOverlay(_ receipt: (reference: String, methodLabel: String, paidAED: Double, resultPayload: [String: Any])) -> some View {
        ZStack {
            Color.black.opacity(0.84).ignoresSafeArea()

            VStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(StaffTheme.emerald.opacity(0.2))
                        .frame(width: 82, height: 82)
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 46))
                        .foregroundStyle(StaffTheme.emerald)
                }

                Text("Payment Confirmed!")
                    .font(.title2.weight(.heavy))
                    .foregroundStyle(StaffTheme.ink)

                Text(String(format: "AED %.2f", receipt.paidAED))
                    .font(.system(size: 30, weight: .black, design: .rounded))
                    .foregroundStyle(StaffTheme.gold)

                VStack(spacing: 8) {
                    receiptLine("Item", title)
                    receiptLine("Method", receipt.methodLabel)
                    receiptLine("Reference", receipt.reference.isEmpty ? "VERIFIED" : String(receipt.reference.prefix(24)))
                    receiptLine("Status", "Succeeded • Settled")
                }
                .padding(14)
                .background(StaffTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: 14))

                Button {
                    let payload = receipt.resultPayload
                    celebrationReceipt = nil
                    onCompleted(payload)
                    dismiss()
                } label: {
                    Text("Done")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(StaffTheme.gold)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(24)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(StaffTheme.emerald.opacity(0.6), lineWidth: 1.5))
            .padding(.horizontal, 24)
        }
    }

    private func receiptLine(_ key: String, _ val: String) -> some View {
        HStack {
            Text(key)
                .font(.caption)
                .foregroundStyle(StaffTheme.textMuted)
            Spacer()
            Text(val)
                .font(.caption.weight(.bold))
                .foregroundStyle(StaffTheme.ink)
                .lineLimit(1)
        }
    }

    private func refreshWalletBalance() async {
        isLoadingWallet = true
        defer { isLoadingWallet = false }
        if let res = try? await StaffAPIClient.shared.get("account/wallet") {
            let d = res.dict("wallet") ?? res.dict("data") ?? res
            walletBalance = d.double("balance", fallback: res.double("balance"))
            let pk = d.string("stripe_publishable_key", fallback: res.string("publishable_key"))
            if pk.hasPrefix("pk_") {
                _ = try? await StaffStripeService.shared.resolvePublishableKey(preferred: pk)
            }
        }
        if allowWalletPayment && !isTopUpPurpose && walletBalance >= effectiveAmountAED {
            selectedMethod = "wallet"
        } else {
            selectedMethod = "card"
        }
    }

    private func executeCheckout(forceStripeSheet: Bool) async {
        errorMessage = nil

        if isTopUpPurpose, !customAmountText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let parsed = Double(customAmountText.trimmingCharacters(in: .whitespacesAndNewlines)),
                  parsed >= 10, parsed <= 50_000 else {
                errorMessage = "Please enter a custom top-up amount between AED 10 and AED 50,000."
                return
            }
        }

        isProcessing = true

        // 1. Direct Lipslay Wallet Fulfillment
        if selectedMethod == "wallet" && !forceStripeSheet {
            do {
                let result = try await performWalletFulfillment()
                isProcessing = false
                withAnimation {
                    celebrationReceipt = (
                        reference: result.string("reference", fallback: "WALLET-\(Int(Date().timeIntervalSince1970))"),
                        methodLabel: "Lipslay Wallet",
                        paidAED: effectiveAmountAED,
                        resultPayload: result
                    )
                }
            } catch {
                isProcessing = false
                errorMessage = (error as? StaffApiError)?.message ?? error.localizedDescription
            }
            return
        }

        // 2. Real-Time Stripe SDK Payment (`LOCK-163`: Zero raw PAN REST posts, zero unpaid optimistic credits!)
        do {
            let useInlineCard = !forceStripeSheet && hasInlineCardEntered
            var tokenizedPmId: String? = nil
            var parsedMonth: UInt = 12
            var parsedYear: UInt = 2028

            if useInlineCard {
                guard cleanCardDigits.count >= 15 else {
                    throw StaffApiError(message: "Please enter all 16 digits of your card number, or clear the fields to use Stripe Payment Sheet.", code: 400)
                }
                let exp = try StaffStripeService.parseExpiry(expiryMMYY)
                parsedMonth = exp.month
                parsedYear = exp.year
                guard cvc.filter(\.isNumber).count >= 3 else {
                    throw StaffApiError(message: "Please enter your 3 or 4-digit CVC security code.", code: 400)
                }

                if let pk = try? await StaffStripeService.shared.resolvePublishableKey() {
                    tokenizedPmId = try? await StaffStripeService.shared.createCardPaymentMethod(
                        number: cleanCardDigits,
                        expMonth: parsedMonth,
                        expYear: parsedYear,
                        cvc: cvc,
                        cardholderName: cardHolderName,
                        publishableKey: pk
                    )
                }
            }

            let initRes = try await initiateBackendStripeIntent(paymentMethodId: tokenizedPmId)
            let dataObj = initRes.dict("data") ?? initRes

            let publishableKey = [
                dataObj.string("publishable_key"),
                dataObj.string("stripe_publishable_key"),
                dataObj.string("stripe_key"),
                dataObj.string("pk"),
                initRes.string("publishable_key"),
                initRes.string("stripe_publishable_key"),
                initRes.string("stripe_key")
            ].first(where: { $0.hasPrefix("pk_") }) ?? ""

            let clientSecret = [
                dataObj.string("client_secret"),
                dataObj.string("payment_intent_client_secret"),
                initRes.string("client_secret"),
                initRes.string("payment_intent_client_secret")
            ].first(where: { $0.contains("_secret_") }) ?? ""

            let checkoutUrlStr = [
                dataObj.string("checkout_url"),
                dataObj.string("url"),
                dataObj.string("payment_url"),
                initRes.string("checkout_url")
            ].first(where: { $0.lowercased().hasPrefix("http") }) ?? ""

            var piId = [
                dataObj.string("payment_intent_id"),
                dataObj.string("intent_id"),
                initRes.string("payment_intent_id")
            ].first(where: { !$0.isEmpty }) ?? ""
            if piId.isEmpty, clientSecret.contains("_secret_") {
                piId = String(clientSecret.components(separatedBy: "_secret_").first ?? "")
            }

            let sessionId = dataObj.string("session_id", fallback: initRes.string("session_id"))
            let customerId = dataObj.string("customer_id", fallback: dataObj.string("stripe_customer_id"))
            let ephemeralKey = dataObj.string("ephemeral_key", fallback: dataObj.string("ephemeral_key_secret"))
            let backendStatus = dataObj.string("status", fallback: initRes.string("status")).lowercased()

            pendingPaymentIntentId = piId
            pendingSessionId = sessionId

            // Case A: `card_direct` + `payment_method_id` already succeeded synchronously on backend
            if tokenizedPmId != nil && (backendStatus == "succeeded" || dataObj.bool("paid") || initRes.bool("paid")) {
                await finalizeVerifiedStripePayment(
                    paymentIntentId: piId.isEmpty ? (tokenizedPmId ?? "pm_verified") : piId,
                    sessionId: sessionId,
                    methodLabel: "\(StaffStripeService.detectCardBrand(cleanCardDigits)) • 3DS"
                )
                return
            }

            // Case B: `card_direct` attached `pm_...` and returned `requires_action` + `client_secret`
            if tokenizedPmId != nil && (backendStatus == "requires_action" || backendStatus == "requires_source_action") && !clientSecret.isEmpty {
                let confirmedPi = try await StaffStripeService.shared.handleNextAction(
                    clientSecret: clientSecret,
                    publishableKey: publishableKey
                )
                await finalizeVerifiedStripePayment(
                    paymentIntentId: confirmedPi,
                    sessionId: sessionId,
                    methodLabel: "\(StaffStripeService.detectCardBrand(cleanCardDigits)) • 3DS"
                )
                return
            }

            // Case C: Confirm inline card via `STPPaymentHandler` (3D-Secure in-app!)
            if useInlineCard && !clientSecret.isEmpty {
                let confirmedPi = try await StaffStripeService.shared.confirmInlineCardPayment(
                    clientSecret: clientSecret,
                    number: cleanCardDigits,
                    expMonth: parsedMonth,
                    expYear: parsedYear,
                    cvc: cvc,
                    cardholderName: cardHolderName,
                    publishableKey: publishableKey
                )
                await finalizeVerifiedStripePayment(
                    paymentIntentId: confirmedPi,
                    sessionId: sessionId,
                    methodLabel: "\(StaffStripeService.detectCardBrand(cleanCardDigits)) • 3DS"
                )
                return
            }

            // Case D: Inline fields empty (or user tapped PaymentSheet) -> Present native `StripePaymentSheet`
            if !clientSecret.isEmpty {
                let confirmedPi = try await StaffStripeService.shared.presentPaymentSheet(
                    clientSecret: clientSecret,
                    publishableKey: publishableKey,
                    customerId: customerId.isEmpty ? nil : customerId,
                    ephemeralKeySecret: ephemeralKey.isEmpty ? nil : ephemeralKey
                )
                await finalizeVerifiedStripePayment(
                    paymentIntentId: confirmedPi,
                    sessionId: sessionId,
                    methodLabel: "Stripe Payment Sheet"
                )
                return
            }

            // Case E: Embedded `WKWebView` `checkout_url` fallback when backend returns Stripe Checkout Session URL
            if !checkoutUrlStr.isEmpty, let url = URL(string: checkoutUrlStr) {
                hostedCheckoutURL = url
                return
            }

            throw StaffApiError(
                message: "Payment session could not be initialized by the billing gateway. No charge was made.",
                code: 502
            )
        } catch {
            isProcessing = false
            let code = (error as? StaffApiError)?.code ?? 0
            if code != 499 {
                errorMessage = (error as? StaffApiError)?.message ?? error.localizedDescription
            }
        }
    }

    private func performWalletFulfillment() async throws -> [String: Any] {
        switch purpose {
        case .walletTopUp:
            throw StaffApiError(message: "Select Debit / Credit Card to top up your Wallet.", code: 400)
        case .powerPass(let multiplier, let packageCode, let autoCompound):
            return try await StaffAPIClient.shared.post("v1/universal/rewards/purchase", body: [
                "multiplier": multiplier,
                "package": packageCode,
                "payment_method": "wallet",
                "auto_compound": autoCompound
            ])
        case .performanceBonus(let payload):
            var body = payload
            body["payment_method"] = "wallet"
            return try await StaffAPIClient.shared.post("staff/performance-bonus/buy", body: body)
        case .growAction(let endpoint, let payload):
            var body = payload
            body["payment_method"] = "wallet"
            return try await StaffAPIClient.shared.post(endpoint, body: body)
        }
    }

    /// Initiates Stripe PaymentIntent via `/account/wallet/topup` -> `/wallet/topup` -> `/stripe/payment-intent`.
    private func initiateBackendStripeIntent(paymentMethodId: String?) async throws -> [String: Any] {
        let amt = effectiveAmountAED
        switch purpose {
        case .powerPass(let multiplier, let packageCode, let autoCompound):
            var body: [String: Any] = [
                "multiplier": multiplier,
                "package": packageCode,
                "payment_method": paymentMethodId != nil ? "card_direct" : "stripe",
                "auto_compound": autoCompound,
                "return_url": "lipslaystaff://stripe-return?stripe_status=success"
            ]
            if let pm = paymentMethodId {
                body["payment_method_id"] = pm
            }
            return try await StaffAPIClient.shared.post("v1/universal/rewards/purchase", body: body)

        case .walletTopUp, .performanceBonus, .growAction:
            var body: [String: Any] = [
                "amount": amt,
                "currency": "AED",
                "payment_method": paymentMethodId != nil ? "card_direct" : "stripe",
                "return_url": "lipslaystaff://stripe-return?stripe_status=success"
            ]
            if let pm = paymentMethodId {
                body["payment_method_id"] = pm
            }

            let topUpRoutes = ["account/wallet/topup", "wallet/topup", "stripe/payment-intent"]
            var lastErr: Error?
            for route in topUpRoutes {
                do {
                    return try await StaffAPIClient.shared.post(route, body: body)
                } catch {
                    lastErr = error
                }
            }
            throw lastErr ?? StaffApiError(message: "Unable to initiate Stripe payment intent.", code: 502)
        }
    }

    /// Confirms Wallet Top-Up via `/account/wallet/topup/confirm` -> `/wallet/topup/confirm` -> `/staff/wallet/topup`.
    private func confirmWalletTopUpOnBackend(paymentIntentId: String, sessionId: String, amount: Double) async throws -> [String: Any] {
        let confirmPayload: [String: Any] = [
            "payment_intent_id": paymentIntentId,
            "session_id": sessionId,
            "amount": amount,
            "currency": "AED"
        ]
        let confirmRoutes = ["account/wallet/topup/confirm", "wallet/topup/confirm", "staff/wallet/topup"]
        var lastError: Error?
        for route in confirmRoutes {
            do {
                return try await StaffAPIClient.shared.post(route, body: confirmPayload)
            } catch {
                lastError = error
            }
        }
        throw lastError ?? StaffApiError(message: "Payment succeeded (\(paymentIntentId)) — wallet balance refresh pending.", code: 500)
    }

    private func finalizeVerifiedStripePayment(paymentIntentId: String, sessionId: String, methodLabel: String) async {
        let amt = effectiveAmountAED
        do {
            var finalRes: [String: Any] = [:]
            switch purpose {
            case .walletTopUp:
                finalRes = try await confirmWalletTopUpOnBackend(paymentIntentId: paymentIntentId, sessionId: sessionId, amount: amt)

            case .powerPass(let multiplier, let packageCode, _):
                finalRes = try await StaffAPIClient.shared.post("v1/universal/rewards/stripe-verify", body: [
                    "payment_intent_id": paymentIntentId,
                    "session_id": sessionId,
                    "multiplier": multiplier,
                    "package": packageCode
                ])

            case .performanceBonus(let payload):
                _ = try await confirmWalletTopUpOnBackend(paymentIntentId: paymentIntentId, sessionId: sessionId, amount: amt)
                var buyBody = payload
                buyBody["payment_method"] = "wallet"
                buyBody["payment_intent_id"] = paymentIntentId
                finalRes = try await StaffAPIClient.shared.post("staff/performance-bonus/buy", body: buyBody)

            case .growAction(let endpoint, let payload):
                _ = try await confirmWalletTopUpOnBackend(paymentIntentId: paymentIntentId, sessionId: sessionId, amount: amt)
                var actBody = payload
                actBody["payment_method"] = "wallet"
                actBody["payment_intent_id"] = paymentIntentId
                finalRes = try await StaffAPIClient.shared.post(endpoint, body: actBody)
            }

            isProcessing = false
            withAnimation {
                celebrationReceipt = (
                    reference: paymentIntentId,
                    methodLabel: methodLabel,
                    paidAED: amt,
                    resultPayload: finalRes
                )
            }
        } catch {
            isProcessing = false
            errorMessage = (error as? StaffApiError)?.message ?? error.localizedDescription
        }
    }
}

// MARK: - 3. Upgraded Wallet, 24H Hold Escrow, Ledger, COD & Verified Withdrawals Hub (`StaffWalletManageView`)

struct StaffWalletManageView: View {
    @Environment(StaffAuthStore.self) private var auth

    @State private var selectedSection = "Overview"
    @State private var balance: Double = 0.0
    @State private var pendingHeld24h: Double = 0.0
    @State private var totalEarned: Double = 0.0
    @State private var pendingPayout: Double = 0.0
    @State private var cashLiability: Double = 0.0
    @State private var cashCollectedTotal: Double = 0.0
    @State private var isLoading = true
    @State private var statusBanner: String?
    @State private var errorBanner: String?

    // Top-Up State (`AED 50 / 100 / 250 / 500 / 1000 / 2500` + Custom `AED 10–50,000`)
    @State private var selectedPresetAED: Double = 100
    @State private var customTopUpText = ""
    @State private var activeTopUpAmount: Double?

    // Ledger, Cash & Withdrawals Data
    @State private var transactions: [[String: Any]] = []
    @State private var cashEntries: [[String: Any]] = []
    @State private var withdrawMethods: [[String: Any]] = []
    @State private var withdrawHistory: [[String: Any]] = []

    // Withdrawal Form (`saved_iban` / `saved_bank_name` prefill + strict `amount <= balance` check)
    @State private var selectedMethodId: String = "bank_transfer"
    @State private var withdrawAmountText = ""
    @State private var bankName = ""
    @State private var iban = ""
    @State private var accountHolder = ""
    @State private var withdrawNote = ""
    @State private var isSubmittingWithdraw = false
    @State private var withdrawErrorText: String?
    @State private var codOrderIdText = ""
    @State private var codHandoffAmountText = ""
    @State private var isRecordingCodHandoff = false

    private let sections = ["Overview", "Ledger", "Cash COD", "Withdraw"]
    private let presets: [Double] = [50, 100, 250, 500, 1000, 2500]

    init() {}

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let msg = statusBanner {
                    HStack {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(.white)
                        Text(msg).font(.caption.weight(.bold)).foregroundStyle(.white)
                        Spacer()
                        Button { statusBanner = nil } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.8))
                        }
                    }
                    .padding(12)
                    .background(StaffTheme.emerald)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                if let err = errorBanner {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.white)
                        Text(err).font(.caption.weight(.bold)).foregroundStyle(.white)
                        Spacer()
                        Button { errorBanner = nil } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.8))
                        }
                    }
                    .padding(12)
                    .background(StaffPalette.danger)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                walletHeroCard

                HStack(spacing: 6) {
                    ForEach(sections, id: \.self) { sec in
                        let active = selectedSection == sec
                        Button {
                            withAnimation(.spring(response: 0.25)) {
                                selectedSection = sec
                            }
                        } label: {
                            Text(sec)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(active ? .white : StaffTheme.textMuted)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(active ? StaffTheme.rose : StaffTheme.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }

                switch selectedSection {
                case "Ledger":
                    ledgerSection
                case "Cash COD":
                    cashLiabilitySection
                case "Withdraw":
                    withdrawSection
                default:
                    overviewSection
                }
            }
            .padding(16)
            .padding(.bottom, 28)
        }
        .background(StaffTheme.background.ignoresSafeArea())
        .navigationTitle("Wallet & Finance")
        .refreshable {
            await loadAllFinanceData()
        }
        .sheet(isPresented: Binding(
            get: { activeTopUpAmount != nil },
            set: { if !$0 { activeTopUpAmount = nil } }
        )) {
            if let amt = activeTopUpAmount {
                StaffUniversalCheckoutSheet(
                    title: "Wallet Top-Up",
                    subtitle: "Instant 3DS-encrypted credit to your Lipslay Specialist Wallet",
                    amountAED: amt,
                    purpose: .walletTopUp,
                    allowWalletPayment: false
                ) { _ in
                    activeTopUpAmount = nil
                    statusBanner = "Wallet top-up completed and verified!"
                    Task { await loadAllFinanceData() }
                }
            }
        }
        .task {
            await loadAllFinanceData()
        }
    }

    private var walletHeroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("AVAILABLE WALLET BALANCE")
                        .font(.caption2.weight(.heavy))
                        .tracking(1)
                        .foregroundStyle(StaffTheme.gold)
                    Text(String(format: "AED %.2f", balance))
                        .font(.system(size: 32, weight: .black, design: .rounded))
                        .foregroundStyle(StaffTheme.ink)
                }
                Spacer()
                Button {
                    let custom = Double(customTopUpText.trimmingCharacters(in: .whitespaces)) ?? 0
                    if custom >= 10 && custom <= 50_000 {
                        activeTopUpAmount = custom
                    } else {
                        activeTopUpAmount = selectedPresetAED
                    }
                } label: {
                    Label("Top Up", systemImage: "plus.circle.fill")
                        .font(.caption.weight(.heavy))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(StaffTheme.gold)
                        .clipShape(Capsule())
                }
            }

            // 24H HOLD (`pending_held`) Escrow Breakdown Strip
            HStack(spacing: 8) {
                Image(systemName: "clock.badge.shield.fill")
                    .font(.caption)
                    .foregroundStyle(StaffTheme.amber)
                Text(String(format: "24H HOLD ESCROW: AED %.2f", pendingHeld24h))
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(StaffTheme.amber)
                Spacer()
                Text("Auto-releases 24h post-service")
                    .font(.system(size: 10))
                    .foregroundStyle(StaffTheme.textMuted)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(StaffTheme.amber.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 10))

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 7) {
                ForEach(presets, id: \.self) { p in
                    let sel = selectedPresetAED == p && customTopUpText.isEmpty
                    Button {
                        customTopUpText = ""
                        selectedPresetAED = p
                    } label: {
                        Text("AED \(Int(p))")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(sel ? .white : StaffTheme.textMuted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(sel ? StaffTheme.rose : StaffTheme.surfaceElevated)
                            .clipShape(Capsule())
                    }
                }
            }

            HStack(spacing: 10) {
                TextField("Custom Top-Up AED (10 – 50,000)", text: $customTopUpText)
                    .keyboardType(.decimalPad)
                    .font(.caption)
                    .padding(9)
                    .background(StaffTheme.surfaceElevated)
                    .foregroundStyle(StaffTheme.ink)
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                if !customTopUpText.isEmpty, let val = Double(customTopUpText), val >= 10, val <= 50_000 {
                    Button {
                        activeTopUpAmount = val
                    } label: {
                        Text("Pay AED \(Int(val))")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(StaffTheme.emerald)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
            }

            Divider().background(StaffTheme.border)

            HStack(spacing: 8) {
                miniMetric(title: "Earned", value: String(format: "AED %.0f", totalEarned), color: StaffTheme.emerald)
                miniMetric(title: "24h Hold", value: String(format: "AED %.0f", pendingHeld24h), color: StaffTheme.amber)
                miniMetric(title: "COD Due", value: String(format: "AED %.0f", cashLiability), color: StaffTheme.rose)
                miniMetric(title: "Withdrawn", value: String(format: "AED %.0f", pendingPayout), color: StaffTheme.gold)
            }
        }
        .padding(18)
        .background(
            LinearGradient(
                colors: [StaffTheme.surfaceElevated, StaffTheme.surface],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(StaffTheme.border, lineWidth: 1))
    }

    private func miniMetric(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 10, weight: .semibold)).foregroundStyle(StaffTheme.textMuted)
            Text(value).font(.caption.weight(.heavy)).foregroundStyle(color).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(StaffTheme.background.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var overviewSection: some View {
        VStack(spacing: 14) {
            NavigationLink(destination: StaffPowerPassAndAffiliateView()) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color.purple.opacity(0.2))
                            .frame(width: 46, height: 46)
                        Image(systemName: "bolt.shield.fill")
                            .font(.title3)
                            .foregroundStyle(StaffTheme.gold)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("1x–10x Power Pass & 25% Affiliate Hub")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Text("200% pool cap, Influencer Plans, Milestones & 48h Escrow")
                            .font(.caption2)
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(StaffTheme.gold)
                }
                .padding(14)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.gold.opacity(0.35), lineWidth: 1))
            }
            .buttonStyle(.plain)

            NavigationLink(destination: StaffGrowHubView()) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(StaffTheme.rose.opacity(0.2))
                            .frame(width: 46, height: 46)
                        Image(systemName: "megaphone.fill")
                            .font(.title3)
                            .foregroundStyle(StaffTheme.rose)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Grow Suite: Boosts, Auto-Ads & 50% OFF Broadcasts")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Text("Scale bookings across all 7 UAE Emirates with Wallet or Stripe")
                            .font(.caption2)
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(StaffTheme.rose)
                }
                .padding(14)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.rose.opacity(0.35), lineWidth: 1))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Recent Wallet Activity")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)
                    Spacer()
                    Button("See All") { selectedSection = "Ledger" }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(StaffTheme.gold)
                }
                if transactions.isEmpty {
                    Text("Completed bookings, bonuses, and wallet top-ups appear here.")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                        .padding(.vertical, 8)
                } else {
                    ForEach(Array(transactions.prefix(5).enumerated()), id: \.offset) { _, tx in
                        ledgerRow(tx)
                    }
                }
            }
            .padding(16)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))
        }
    }

    private var ledgerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Earnings & Wallet Ledger (\(transactions.count))")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(StaffTheme.ink)

            if transactions.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.title2)
                        .foregroundStyle(StaffTheme.textMuted)
                    Text("No ledger entries yet")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)
                }
                .frame(maxWidth: .infinity)
                .padding(24)
            } else {
                ForEach(Array(transactions.enumerated()), id: \.offset) { _, tx in
                    ledgerRow(tx)
                    Divider().background(StaffTheme.border.opacity(0.5))
                }
            }
        }
        .padding(16)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))
    }

    private func ledgerRow(_ tx: [String: Any]) -> some View {
        let type = tx.string("type", fallback: tx.string("direction", fallback: "credit")).lowercased()
        let isDebit = type.contains("debit") || type.contains("withdraw") || type.contains("deduct") || tx.double("amount") < 0
        let amt = abs(tx.double("amount", fallback: tx.double("price")))
        let title = tx.string("description", fallback: tx.string("title", fallback: tx.string("note", fallback: "Wallet Transaction")))
        let dateStr = tx.string("created_at_human", fallback: tx.string("date", fallback: tx.string("created_at")))

        return HStack(spacing: 12) {
            Image(systemName: isDebit ? "arrow.up.right.circle.fill" : "arrow.down.left.circle.fill")
                .font(.title3)
                .foregroundStyle(isDebit ? StaffTheme.rose : StaffTheme.emerald)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(StaffTheme.ink)
                    .lineLimit(2)
                Text(dateStr)
                    .font(.system(size: 10))
                    .foregroundStyle(StaffTheme.textMuted)
            }
            Spacer()
            Text(String(format: "%@AED %.2f", isDebit ? "-" : "+", amt))
                .font(.caption.weight(.heavy))
                .foregroundStyle(isDebit ? StaffTheme.rose : StaffTheme.emerald)
        }
        .padding(.vertical, 4)
    }

    private var cashLiabilitySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("COD Cash Collection & Liability", systemImage: "banknote.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffTheme.gold)
                    Spacer()
                    Text(cashLiability > 0 ? "DUE" : "CLEAR")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(cashLiability > 0 ? StaffTheme.amber : StaffTheme.emerald)
                        .clipShape(Capsule())
                }
                Text("When clients pay cash on delivery (COD), platform commission liability is tracked here.")
                    .font(.caption)
                    .foregroundStyle(StaffTheme.textMuted)

                HStack(spacing: 12) {
                    miniMetric(title: "Total Cash Collected", value: String(format: "AED %.2f", cashCollectedTotal), color: StaffTheme.ink)
                    miniMetric(title: "Platform Liability Due", value: String(format: "AED %.2f", cashLiability), color: StaffTheme.amber)
                }

                if cashLiability > 0 {
                    Button {
                        activeTopUpAmount = max(10, cashLiability)
                    } label: {
                        Text(String(format: "Settle AED %.2f via Card Top-Up", cashLiability))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(StaffTheme.gold)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
            .padding(16)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))

            VStack(alignment: .leading, spacing: 10) {
                Text("Record COD Cash Handoff")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(StaffTheme.ink)
                HStack(spacing: 8) {
                    TextField("Order #", text: $codOrderIdText)
                        .keyboardType(.numberPad)
                        .font(.caption)
                        .padding(10)
                        .background(StaffTheme.surfaceElevated)
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    TextField("Amount (AED)", text: $codHandoffAmountText)
                        .keyboardType(.decimalPad)
                        .font(.caption)
                        .padding(10)
                        .background(StaffTheme.surfaceElevated)
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    Button {
                        Task { await recordCodHandoff() }
                    } label: {
                        Text(isRecordingCodHandoff ? "Saving..." : "Record")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(StaffTheme.gold)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .disabled(isRecordingCodHandoff)
                }
            }
            .padding(16)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))

            if !cashEntries.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Recent Cash Collections")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)
                    ForEach(Array(cashEntries.enumerated()), id: \.offset) { _, c in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Order #\(c.int("order_id", fallback: c.int("id")))")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(StaffTheme.ink)
                                Text(c.string("created_at", fallback: c.string("date", fallback: "COD Settlement")))
                                    .font(.system(size: 10))
                                    .foregroundStyle(StaffTheme.textMuted)
                            }
                            Spacer()
                            StaffStatusBadge(status: c.string("status", fallback: c.string("receipt_url").isEmpty ? "Recorded" : "Verified"))
                            Text("AED \(c.string("amount", fallback: "0"))")
                                .font(.caption.weight(.heavy))
                                .foregroundStyle(StaffTheme.gold)
                        }
                        .padding(.vertical, 4)
                    }
                }
                .padding(16)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 18))
            }
        }
    }

    private var withdrawSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Escrow vs Available Breakdown Card
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("AVAILABLE TO WITHDRAW")
                        .font(.system(size: 9.5, weight: .heavy))
                        .foregroundStyle(StaffTheme.emerald)
                    Text(String(format: "AED %.2f", balance))
                        .font(.headline.weight(.black))
                        .foregroundStyle(StaffTheme.ink)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(StaffTheme.emerald.opacity(0.45), lineWidth: 1))

                VStack(alignment: .leading, spacing: 4) {
                    Text("24H HOLD ESCROW")
                        .font(.system(size: 9.5, weight: .heavy))
                        .foregroundStyle(StaffTheme.amber)
                    Text(String(format: "AED %.2f", pendingHeld24h))
                        .font(.headline.weight(.black))
                        .foregroundStyle(StaffTheme.amber)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(StaffTheme.amber.opacity(0.45), lineWidth: 1))
            }

            VStack(alignment: .leading, spacing: 12) {
                Text("UAE Bank IBAN Payout Request")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(StaffTheme.ink)

                if let wErr = withdrawErrorText {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.octagon.fill")
                            .foregroundStyle(.white)
                        Text(wErr)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(StaffPalette.danger)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                if !withdrawMethods.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(withdrawMethods.enumerated()), id: \.offset) { _, m in
                                let mid = m.string("id", fallback: m.string("code", fallback: m.string("name", fallback: "bank_transfer")))
                                let active = selectedMethodId == mid
                                Button {
                                    selectedMethodId = mid
                                } label: {
                                    Text(m.string("name", fallback: m.string("title", fallback: "UAE Bank IBAN")))
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(active ? .black : StaffTheme.ink)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(active ? StaffTheme.gold : StaffTheme.surfaceElevated)
                                        .clipShape(Capsule())
                                }
                            }
                        }
                    }
                }

                TextField("Account Holder Full Name", text: $accountHolder)
                    .padding(11).background(StaffTheme.surfaceElevated).foregroundStyle(StaffTheme.ink).clipShape(RoundedRectangle(cornerRadius: 10))
                TextField("UAE Bank Name (e.g. Emirates NBD / ADCB / FAB)", text: $bankName)
                    .padding(11).background(StaffTheme.surfaceElevated).foregroundStyle(StaffTheme.ink).clipShape(RoundedRectangle(cornerRadius: 10))
                TextField("UAE IBAN (AE... 23 characters)", text: $iban)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .padding(11).background(StaffTheme.surfaceElevated).foregroundStyle(StaffTheme.ink).clipShape(RoundedRectangle(cornerRadius: 10))
                TextField(String(format: "Withdrawal Amount in AED (Max %.2f)", balance), text: $withdrawAmountText)
                    .keyboardType(.decimalPad)
                    .padding(11).background(StaffTheme.surfaceElevated).foregroundStyle(StaffTheme.ink).clipShape(RoundedRectangle(cornerRadius: 10))
                TextField("Payout Notes (optional)", text: $withdrawNote)
                    .padding(11).background(StaffTheme.surfaceElevated).foregroundStyle(StaffTheme.ink).clipShape(RoundedRectangle(cornerRadius: 10))

                HStack(spacing: 10) {
                    Button {
                        Task {
                            await savePayoutIbanPreferences()
                        }
                    } label: {
                        Text("Save IBAN")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(StaffTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }

                    Button {
                        Task { await submitWithdrawal() }
                    } label: {
                        Text(isSubmittingWithdraw ? "Submitting..." : "Withdraw Now")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(StaffTheme.emerald)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .disabled(withdrawAmountText.trimmingCharacters(in: .whitespaces).isEmpty || isSubmittingWithdraw)
                }
            }
            .padding(16)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18))

            VStack(alignment: .leading, spacing: 10) {
                Text("Withdrawal History (\(withdrawHistory.count))")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(StaffTheme.ink)
                if withdrawHistory.isEmpty {
                    Text("No withdrawal requests submitted yet.")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                } else {
                    ForEach(Array(withdrawHistory.enumerated()), id: \.offset) { _, w in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("AED \(w.string("amount", fallback: "0"))")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(StaffTheme.ink)
                                let bName = w.string("bank_name")
                                let dt = w.string("created_at_human", fallback: w.string("created_at", fallback: "Bank Transfer"))
                                Text(bName.isEmpty ? dt : "\(bName) • \(dt)")
                                    .font(.caption2)
                                    .foregroundStyle(StaffTheme.textMuted)
                            }
                            Spacer()
                            StaffStatusBadge(status: w.string("status", fallback: "Pending"))
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .padding(16)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18))
        }
    }

    private func loadAllFinanceData() async {
        isLoading = true
        defer { isLoading = false }
        let uid = auth.user?.id ?? StaffSessionStore.shared.userId

        if let res = try? await StaffAPIClient.shared.get("account/wallet") {
            let w = res.dict("wallet") ?? res.dict("data") ?? res
            balance = w.double("available_balance", fallback: w.double("balance", fallback: res.double("balance", fallback: balance)))
            pendingHeld24h = w.double("pending_held", fallback: w.double("escrow_balance", fallback: w.double("on_hold_24h", fallback: res.double("pending_held"))))
            totalEarned = w.double("total_earned", fallback: w.double("lifetime_earnings", fallback: totalEarned))
            pendingPayout = w.double("withdrawn_total", fallback: w.double("pending_withdraw", fallback: pendingPayout))
            let walletLiability = w.double("cash_liability", fallback: w.double("cod_liability", fallback: -1))
            if walletLiability >= 0 { cashLiability = walletLiability }

            let prefillIban = w.string("saved_iban", fallback: w.string("iban", fallback: res.string("saved_iban")))
            let prefillBank = w.string("saved_bank_name", fallback: w.string("bank_name", fallback: res.string("saved_bank_name")))
            if !prefillIban.isEmpty && iban.isEmpty { iban = prefillIban }
            if !prefillBank.isEmpty && bankName.isEmpty { bankName = prefillBank }
            if accountHolder.isEmpty {
                accountHolder = w.string("account_holder_name", fallback: w.string("account_holder", fallback: auth.user?.name ?? ""))
            }

            let walletTx = w.dictArray("transactions").isEmpty ? res.dictArray("transactions") : w.dictArray("transactions")
            if !walletTx.isEmpty { transactions = walletTx }
        }

        if let txRes = try? await StaffAPIClient.shared.get("getTransactions", query: ["user_id": "\(uid)"]) {
            let list = txRes.dictArray("transactions").isEmpty ? txRes.dictArray("data") : txRes.dictArray("transactions")
            if !list.isEmpty { transactions = list }
        }

        if let mRes = try? await StaffAPIClient.shared.get("getWithdrawPaymentMethods") {
            let methods = mRes.dictArray("methods").isEmpty ? mRes.dictArray("data") : mRes.dictArray("methods")
            if !methods.isEmpty {
                withdrawMethods = methods
                if let firstId = methods.first?.string("id"), !firstId.isEmpty {
                    selectedMethodId = firstId
                }
            }
        }

        if let wRes = try? await StaffAPIClient.shared.get("getWithdraws", query: ["user_id": "\(uid)"]) {
            withdrawHistory = wRes.dictArray("withdraws").isEmpty ? wRes.dictArray("data") : wRes.dictArray("withdraws")
        }

        // Hydrate COD / Cash Collection ledger from real `staff/orders` + `getWithdraws`
        var codItems: [[String: Any]] = []
        var computedCollected: Double = 0
        var computedLiability: Double = 0
        if let ordRes = try? await StaffAPIClient.shared.get("staff/orders") {
            let ordRoot = ordRes.dict("data") ?? ordRes
            let ordersList = ordRes.dictArray("orders").isEmpty
                ? (ordRoot.dictArray("orders").isEmpty ? ordRes.dictArray("data") : ordRoot.dictArray("orders"))
                : ordRes.dictArray("orders")
            for o in ordersList {
                let payMethod = o.string("payment_method", fallback: o.string("payment_type", fallback: o.string("payment_mode"))).lowercased()
                let isCod = o.bool("is_cod") || payMethod.contains("cash") || payMethod.contains("cod") || o.double("cod_amount") > 0 || o.double("cash_collected") > 0
                guard isCod else { continue }
                let amt = o.double("cash_collected", fallback: o.double("cod_amount", fallback: o.double("total", fallback: o.double("amount"))))
                let settled = o.bool("cash_settled") || o.bool("cod_settled") || o.string("cod_status").lowercased() == "settled"
                let dueAmt = o.double("platform_commission", fallback: settled ? 0 : amt * 0.2)
                computedCollected += max(0, amt)
                if !settled { computedLiability += max(0, dueAmt) }
                codItems.append([
                    "id": o.int("id"),
                    "order_id": o.int("order_id", fallback: o.int("id")),
                    "amount": String(format: "%.2f", amt),
                    "status": settled ? "Settled" : (o.string("cod_status").isEmpty ? "COD Recorded" : o.string("cod_status")),
                    "created_at": o.string("appointment_date", fallback: o.string("created_at", fallback: "COD Order"))
                ])
            }
        }
        for w in withdrawHistory {
            let kind = w.string("type", fallback: w.string("payment_method")).lowercased()
            if kind.contains("cash") || kind.contains("cod") {
                codItems.append([
                    "id": w.int("id"),
                    "order_id": w.int("order_id", fallback: w.int("id")),
                    "amount": w.string("amount", fallback: "0"),
                    "status": w.string("status", fallback: "Settled"),
                    "created_at": w.string("created_at_human", fallback: w.string("created_at", fallback: "COD Handoff"))
                ])
            }
        }
        if !codItems.isEmpty {
            cashEntries = codItems
            cashCollectedTotal = computedCollected
            if cashLiability == 0 {
                cashLiability = computedLiability
            }
        }
    }

    private func savePayoutIbanPreferences() async {
        withdrawErrorText = nil
        statusBanner = nil
        let cleanHolder = accountHolder.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBank = bankName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanIban = iban.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: " ", with: "").uppercased()

        guard !cleanBank.isEmpty, cleanIban.count >= 15 else {
            withdrawErrorText = "Please enter a valid UAE Bank Name and IBAN (minimum 15 characters)."
            return
        }

        let uid = auth.user?.id ?? StaffSessionStore.shared.userId
        let body: [String: Any] = [
            "user_id": uid,
            "account_holder_name": cleanHolder,
            "account_holder": cleanHolder,
            "bank_name": cleanBank,
            "iban": cleanIban
        ]
        do {
            _ = try await StaffAPIClient.shared.post("v1/universal/partner-network/wallet/payout-preferences", body: body)
            iban = cleanIban
            statusBanner = "Bank IBAN & payout preferences saved!"
        } catch {
            do {
                _ = try await StaffAPIClient.shared.post("staff/profile", body: body)
                iban = cleanIban
                statusBanner = "Bank IBAN saved to specialist profile!"
            } catch let fallbackErr {
                withdrawErrorText = (fallbackErr as? StaffApiError)?.message
                    ?? (error as? StaffApiError)?.message
                    ?? "Could not save bank IBAN right now. Please check connection."
            }
        }
    }

    private func recordCodHandoff() async {
        errorBanner = nil
        statusBanner = nil
        let orderId = Int(codOrderIdText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        guard let amount = Double(codHandoffAmountText.trimmingCharacters(in: .whitespacesAndNewlines)), amount > 0 else {
            errorBanner = "Please enter a valid COD handoff amount in AED."
            return
        }
        isRecordingCodHandoff = true
        defer { isRecordingCodHandoff = false }
        let uid = auth.user?.id ?? StaffSessionStore.shared.userId
        do {
            _ = try await StaffAPIClient.shared.post("cashCollection", body: [
                "order_id": orderId,
                "user_id": uid,
                "amount": amount,
                "notes": orderId > 0 ? "COD Handoff for Order #\(orderId)" : "COD Cash Handoff"
            ])
            codOrderIdText = ""
            codHandoffAmountText = ""
            statusBanner = String(format: "Recorded COD handoff of AED %.2f!", amount)
            await loadAllFinanceData()
        } catch {
            errorBanner = (error as? StaffApiError)?.message ?? "Could not record COD handoff. Please retry."
        }
    }

    /// Strict Withdrawal Handler: Validates `amt <= balance`, requires IBAN & Bank Name, NEVER shows fake success on failure!
    private func submitWithdrawal() async {
        withdrawErrorText = nil
        statusBanner = nil

        guard let amt = Double(withdrawAmountText.trimmingCharacters(in: .whitespacesAndNewlines)), amt > 0 else {
            withdrawErrorText = "Please enter a valid withdrawal amount in AED."
            return
        }
        guard amt <= balance else {
            withdrawErrorText = String(
                format: "Amount (AED %.2f) exceeds your available withdrawable balance (AED %.2f). Funds in 24h Hold release automatically after 24 hours.",
                amt, balance
            )
            return
        }
        let cleanBank = bankName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanIban = iban.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: " ", with: "").uppercased()
        guard !cleanBank.isEmpty else {
            withdrawErrorText = "Please enter your UAE Bank Name."
            return
        }
        guard cleanIban.count >= 15 else {
            withdrawErrorText = "Please enter a valid UAE IBAN (starting with AE...)."
            return
        }

        isSubmittingWithdraw = true
        defer { isSubmittingWithdraw = false }
        let uid = auth.user?.id ?? StaffSessionStore.shared.userId

        let payload: [String: Any] = [
            "user_id": uid,
            "amount": amt,
            "payment_method": selectedMethodId,
            "payment_method_id": selectedMethodId,
            "bank_name": cleanBank,
            "iban": cleanIban,
            "account_holder": accountHolder.trimmingCharacters(in: .whitespacesAndNewlines),
            "notes": withdrawNote.trimmingCharacters(in: .whitespacesAndNewlines)
        ]

        do {
            _ = try await StaffAPIClient.shared.post("withdraw", body: payload)
            withdrawAmountText = ""
            withdrawNote = ""
            statusBanner = String(format: "Withdrawal of AED %.2f submitted!", amt)
            await loadAllFinanceData()
        } catch let primaryErr {
            do {
                _ = try await StaffAPIClient.shared.post("expert/payout-request", body: payload)
                withdrawAmountText = ""
                withdrawNote = ""
                statusBanner = String(format: "Withdrawal request of AED %.2f submitted!", amt)
                await loadAllFinanceData()
            } catch {
                do {
                    _ = try await StaffAPIClient.shared.post("staff/payout", body: payload)
                    withdrawAmountText = ""
                    withdrawNote = ""
                    statusBanner = String(format: "Withdrawal request of AED %.2f submitted!", amt)
                    await loadAllFinanceData()
                } catch let fallbackErr {
                    let msg = (fallbackErr as? StaffApiError)?.message
                        ?? (primaryErr as? StaffApiError)?.message
                        ?? primaryErr.localizedDescription
                    withdrawErrorText = msg
                }
            }
        }
    }
}

// MARK: - 4. Power Pass, Influencer Plans & 25% Affiliate Hub (`StaffPowerPassAndAffiliateView`)

struct StaffRewardsAffiliateView: View {
    init() {}

    var body: some View {
        StaffPowerPassAndAffiliateView()
    }
}

struct StaffPowerPassAndAffiliateView: View {
    @Environment(StaffAuthStore.self) private var auth

    /// Guideline `3.1.1`: Power Pass digital purchases are gated off when Apple IAP SDK is disabled.
    private let appleIapSdkEnabled = false

    @State private var selectedTab = "Power Pass" // "Power Pass", "Influencer Plans", "Affiliate & Referrals"
    @State private var isLoading = true
    @State private var banner: String?

    // Dashboard State
    @State private var claimableBalance: Double = 0.0
    @State private var promoWalletBalance: Double = 0.0
    @State private var pendingEscrow48h: Double = 0.0
    @State private var totalPoolEarned: Double = 0.0
    @State private var commissionEarned: Double = 0.0
    @State private var invitesCount: Int = 0
    @State private var autoCompoundEnabled: Bool = false
    @State private var promoCode: String = ""
    @State private var vanityDraft: String = ""
    @State private var isSavingVanity = false

    @State private var packages: [[String: Any]] = []
    @State private var activePasses: [[String: Any]] = []
    @State private var quests: [[String: Any]] = []
    @State private var commissionLedger: [[String: Any]] = []
    @State private var inviteLedger: [[String: Any]] = []

    // Purchase & Claim Sheets
    @State private var selectedPurchasePackage: [String: Any]?
    @State private var showClaimSheet = false
    @State private var copiedToast = false

    private var referralShareURL: String {
        let code = promoCode.isEmpty ? StaffSessionStore.shared.activeReferralCode : promoCode
        return "https://lipslay.ae/r/\(code)"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let msg = banner {
                    HStack {
                        Image(systemName: "sparkles").foregroundStyle(.black)
                        Text(msg).font(.caption.weight(.bold)).foregroundStyle(.black)
                        Spacer()
                        Button { banner = nil } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.black.opacity(0.65))
                        }
                    }
                    .padding(12)
                    .background(StaffTheme.gold)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                executiveSummaryCard
                promoAndEscrowKpiRow
                milestoneBonusCard

                HStack(spacing: 6) {
                    ForEach(["Power Pass", "Influencer Plans", "Affiliate & Referrals"], id: \.self) { tab in
                        let active = selectedTab == tab
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                selectedTab = tab
                            }
                        } label: {
                            Text(tab)
                                .font(.system(size: 11, weight: .bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .foregroundStyle(active ? .white : StaffTheme.textMuted)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .padding(.horizontal, 4)
                                .background(active ? StaffTheme.rose : StaffTheme.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }

                if selectedTab == "Power Pass" {
                    powerPassTabContent
                } else if selectedTab == "Influencer Plans" {
                    influencerPlansTabContent
                } else {
                    affiliateAndQRTabContent
                }
            }
            .padding(16)
            .padding(.bottom, 28)
        }
        .background(StaffTheme.background.ignoresSafeArea())
        .navigationTitle("Power Pass & Affiliate")
        .refreshable {
            await loadRewardsDashboard()
        }
        .sheet(isPresented: Binding(
            get: { appleIapSdkEnabled && selectedPurchasePackage != nil },
            set: { if !$0 { selectedPurchasePackage = nil } }
        )) {
            if appleIapSdkEnabled, let pkg = selectedPurchasePackage {
                let mult = pkg.int("multiplier", fallback: 1)
                let price = pkg.double("price", fallback: Double(mult * 100))
                let code = pkg.string("code", fallback: "pass_\(mult)x")
                StaffUniversalCheckoutSheet(
                    title: pkg.string("title", fallback: "\(mult)x Power Pass"),
                    subtitle: String(format: "AED %.0f → AED %.0f (200%% Pool Cap)", price, price * 2),
                    amountAED: price,
                    purpose: .powerPass(multiplier: mult, packageCode: code, autoCompound: autoCompoundEnabled),
                    allowWalletPayment: true
                ) { _ in
                    selectedPurchasePackage = nil
                    banner = "🎉 \(mult)x Power Pass activated (200% cap)!"
                    Task { await loadRewardsDashboard() }
                }
            }
        }
        .sheet(isPresented: $showClaimSheet) {
            StaffRewardsClaimSheet(claimableBalance: claimableBalance) { msg in
                banner = msg
                Task { await loadRewardsDashboard() }
            }
        }
        .task {
            await loadRewardsDashboard()
        }
    }

    private var executiveSummaryCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("CLAIMABLE REWARDS & POOL")
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(1.1)
                        .foregroundStyle(StaffTheme.gold)
                    Text(String(format: "AED %.2f", claimableBalance))
                        .font(.system(size: 30, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                    Text(String(format: "Lifetime Pool + Affiliate: AED %.2f • %d Joined Friends", totalPoolEarned + commissionEarned, invitesCount))
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.85))
                }
                Spacer()
                Button {
                    showClaimSheet = true
                } label: {
                    Text("Claim Payout")
                        .font(.caption.weight(.heavy))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(StaffTheme.gold)
                        .clipShape(Capsule())
                }
            }

            if appleIapSdkEnabled {
                Toggle(isOn: Binding(
                    get: { autoCompoundEnabled },
                    set: { newValue in
                        autoCompoundEnabled = newValue
                        Task {
                            _ = try? await StaffAPIClient.shared.post("v1/universal/rewards/auto-compound", body: [
                                "enabled": newValue,
                                "auto_compound": newValue ? 1 : 0
                            ])
                            banner = newValue ? "Auto-Compound enabled for 200% faster cap!" : "Auto-Compound paused."
                        }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-Compound Daily Pool Shares")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                        Text("Automatically roll rewards into new Power Pass shares")
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }
                .tint(StaffTheme.emerald)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.gold)
                    Text("Partner Tier & Earned Rewards Overview (Read-Only)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white.opacity(0.88))
                    Spacer()
                }
            }
        }
        .padding(18)
        .background(StaffPalette.heroGradient)
        .clipShape(RoundedRectangle(cornerRadius: 22))
    }

    private var promoAndEscrowKpiRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Label("Promo Wallet", systemImage: "sparkles")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(StaffTheme.gold)
                Text(String(format: "AED %.2f", promoWalletBalance))
                    .font(.headline.weight(.black))
                    .foregroundStyle(StaffTheme.ink)
                Text("Ad & Boost credits")
                    .font(.system(size: 10))
                    .foregroundStyle(StaffTheme.textMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(StaffTheme.gold.opacity(0.4), lineWidth: 1))

            VStack(alignment: .leading, spacing: 4) {
                Label("48h Pending Escrow", systemImage: "hourglass")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(StaffTheme.amber)
                Text(String(format: "AED %.2f", pendingEscrow48h))
                    .font(.headline.weight(.black))
                    .foregroundStyle(StaffTheme.amber)
                Text("Anti-fraud referral hold")
                    .font(.system(size: 10))
                    .foregroundStyle(StaffTheme.textMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(StaffTheme.amber.opacity(0.4), lineWidth: 1))
        }
    }

    private var milestoneBonusCard: some View {
        let ratio = min(1.0, max(0.0, Double(invitesCount) / 10.0))
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Referral Milestone Bonus Bar", systemImage: "flag.2.crossed.fill")
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(StaffTheme.gold)
                Spacer()
                Text("\(invitesCount) / 10 Friends")
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(StaffTheme.emerald)
            }

            ProgressView(value: ratio)
                .tint(StaffTheme.emerald)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    milestoneFirstCapsule
                    Spacer(minLength: 4)
                    milestoneSecondCapsule
                }
                VStack(alignment: .leading, spacing: 6) {
                    milestoneFirstCapsule
                    milestoneSecondCapsule
                }
            }
        }
        .padding(14)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))
    }

    private var milestoneFirstCapsule: some View {
        HStack(spacing: 5) {
            Image(systemName: invitesCount >= 5 ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(invitesCount >= 5 ? StaffTheme.emerald : StaffTheme.gold)
            Text("5 Friends = AED 50")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(StaffTheme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(StaffTheme.surfaceElevated)
        .clipShape(Capsule())
    }

    private var milestoneSecondCapsule: some View {
        HStack(spacing: 5) {
            Image(systemName: invitesCount >= 10 ? "checkmark.circle.fill" : "bolt.shield.fill")
                .foregroundStyle(invitesCount >= 10 ? StaffTheme.emerald : StaffTheme.rose)
            Text("10 Friends = Free Power Pass")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(StaffTheme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(StaffTheme.surfaceElevated)
        .clipShape(Capsule())
    }

    private var powerPassTabContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !activePasses.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Active Power Passes (\(activePasses.count))")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)

                    ForEach(Array(activePasses.enumerated()), id: \.offset) { _, pass in
                        let earned = pass.double("earned_amount", fallback: pass.double("earned"))
                        let cap = max(1, pass.double("cap_amount", fallback: pass.double("max_payout", fallback: 200)))
                        let ratio = min(1.0, max(0.0, earned / cap))
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(pass.string("title", fallback: "\(pass.int("multiplier", fallback: 1))x Power Pass"))
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(StaffTheme.ink)
                                Spacer()
                                Text(String(format: "%.0f%% of 200%% Cap", ratio * 100))
                                    .font(.caption2.weight(.heavy))
                                    .foregroundStyle(StaffTheme.gold)
                            }
                            ProgressView(value: ratio)
                                .tint(StaffTheme.emerald)
                            HStack {
                                Text(String(format: "Earned: AED %.2f", earned))
                                Spacer()
                                Text(String(format: "Cap: AED %.2f", cap))
                            }
                            .font(.caption2)
                            .foregroundStyle(StaffTheme.textMuted)
                        }
                        .padding(14)
                        .background(StaffTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                }
                .padding(16)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 18))
            }

            Text(appleIapSdkEnabled ? "Activate a 200% Pool Cap Power Pass" : "Partner Tier & Power Pass Overview")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(StaffTheme.ink)

            if packages.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "bolt.shield")
                        .font(.title2)
                        .foregroundStyle(StaffTheme.gold)
                    Text("No Power Pass Tiers Loaded")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)
                    Text("Active Power Passes and earned partner milestone rewards appear here.")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(20)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            } else {
                ForEach(Array(packages.enumerated()), id: \.offset) { _, pkg in
                    let mult = pkg.int("multiplier", fallback: 1)
                    let price = pkg.double("price", fallback: pkg.double("amount", fallback: Double(mult * 100)))
                    let cap = pkg.double("cap", fallback: pkg.double("cap_amount", fallback: price * 2))

                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14)
                                .fill(StaffTheme.gold.opacity(0.16))
                                .frame(width: 54, height: 54)
                            Text("\(mult)x")
                                .font(.title3.weight(.black))
                                .foregroundStyle(StaffTheme.gold)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text(pkg.string("title", fallback: "\(mult)x Power Pass"))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(StaffTheme.ink)
                            Text(String(format: "Pool Cap: AED %.0f (200%%)", cap))
                                .font(.caption)
                                .foregroundStyle(StaffTheme.emerald)
                        }
                        Spacer()
                        if appleIapSdkEnabled {
                            Button {
                                selectedPurchasePackage = [
                                    "multiplier": mult,
                                    "price": price,
                                    "code": pkg.string("code", fallback: "pass_\(mult)x"),
                                    "title": pkg.string("title", fallback: "\(mult)x Power Pass")
                                ]
                            } label: {
                                Text("AED \(Int(price))")
                                    .font(.caption.weight(.heavy))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 9)
                                    .background(StaffTheme.rose)
                                    .clipShape(Capsule())
                            }
                        } else {
                            Text("\(mult)x Tier")
                                .font(.caption2.weight(.heavy))
                                .foregroundStyle(StaffTheme.gold)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(StaffTheme.gold.opacity(0.14))
                                .clipShape(Capsule())
                        }
                    }
                    .padding(14)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))
                }
            }
        }
    }

    private var influencerPlansTabContent: some View {
        return VStack(alignment: .leading, spacing: 12) {
            Text("Partner & Influencer Milestones")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(StaffTheme.ink)

            if quests.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "star.circle")
                        .font(.title2)
                        .foregroundStyle(StaffTheme.gold)
                    Text("No Partner Milestone Tiers Yet")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)
                    Text("Partner milestone tiers and bonus progress from your Lipslay account will appear here.")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(20)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            } else {
                ForEach(Array(quests.enumerated()), id: \.offset) { idx, q in
                    let target = max(1, q.double("target", fallback: Double((idx + 1) * 10)))
                    let prog = q.double("progress", fallback: q.double("current", fallback: Double(invitesCount)))
                    let ratio = min(1.0, max(0.0, prog / target))

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(q.string("title", fallback: "Tier \(idx + 1) Influencer Plan"))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(StaffTheme.ink)
                            Spacer()
                            Text("\(Int(prog))/\(Int(target))")
                                .font(.caption.weight(.heavy))
                                .foregroundStyle(StaffTheme.gold)
                        }
                        Text(q.string("desc", fallback: q.string("description", fallback: "Grow bookings & transformations across 7 UAE Emirates")))
                            .font(.caption)
                            .foregroundStyle(StaffTheme.textMuted)
                        ProgressView(value: ratio)
                            .tint(StaffTheme.rose)
                        Label(q.string("reward", fallback: "Pool Bonus Unlock"), systemImage: "gift.fill")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(StaffTheme.emerald)
                    }
                    .padding(16)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))
                }
            }
        }
    }

    private var affiliateAndQRTabContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("25% Referral Promo Code & Salon QR")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Text("Clients get VIP discount & you earn 25% affiliate commission")
                            .font(.caption2)
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                    Spacer()
                }

                if let qrImage = generateQRCodeImage(from: referralShareURL) {
                    Image(uiImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 168, height: 168)
                        .padding(12)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                }

                HStack {
                    let displayCode = promoCode.isEmpty ? StaffSessionStore.shared.activeReferralCode : promoCode
                    Text(displayCode)
                        .font(.headline.monospaced().weight(.black))
                        .foregroundStyle(StaffTheme.gold)
                    Spacer()
                    Button {
                        UIPasteboard.general.string = displayCode
                        copiedToast = true
                    } label: {
                        Text(copiedToast ? "Copied!" : "Copy Code")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(StaffTheme.gold)
                            .clipShape(Capsule())
                    }

                    ShareLink(item: "Book luxury salon & spa services on Lipslay UAE with my VIP code \(displayCode): \(referralShareURL)") {
                        Image(systemName: "square.and.arrow.up")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(8)
                            .background(StaffTheme.rose)
                            .clipShape(Circle())
                    }
                }
                .padding(12)
                .background(StaffTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: 12))

                HStack(spacing: 8) {
                    TextField("Customize Vanity Code (e.g. GLAMBYNOUR)", text: $vanityDraft)
                        .textInputAutocapitalization(.characters)
                        .font(.caption)
                        .padding(10)
                        .background(StaffTheme.surfaceElevated)
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                    Button {
                        Task { await saveVanityCode() }
                    } label: {
                        Text(isSavingVanity ? "..." : "Claim")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(StaffTheme.emerald)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .disabled(vanityDraft.trimmingCharacters(in: .whitespaces).count < 3 || isSavingVanity)
                }
            }
            .padding(16)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))

            // Invited & Joined History
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Invited & Joined History (\(inviteLedger.count))")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)
                    Spacer()
                    Text("\(invitesCount) Active")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(StaffTheme.emerald)
                }

                if inviteLedger.isEmpty {
                    Text("Friends and clients who sign up using your referral code or QR link appear here.")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                } else {
                    ForEach(Array(inviteLedger.prefix(20).enumerated()), id: \.offset) { _, row in
                        HStack {
                            StaffAvatarView(url: row.string("avatar"), name: row.string("name", fallback: "Member"), size: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.string("name", fallback: row.string("masked_phone", fallback: "Referred Member")))
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(StaffTheme.ink)
                                Text(row.string("joined_at_human", fallback: row.string("created_at", fallback: "Joined via VIP Link")))
                                    .font(.system(size: 10))
                                    .foregroundStyle(StaffTheme.textMuted)
                            }
                            Spacer()
                            StaffStatusBadge(status: row.string("status", fallback: "Joined"))
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .padding(16)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))

            // 25% Commission Ledger
            VStack(alignment: .leading, spacing: 10) {
                Text("25% Affiliate Commission Ledger (\(commissionLedger.count))")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(StaffTheme.ink)

                if commissionLedger.isEmpty {
                    Text("Verified booking commissions settle automatically after the 48h Pending Escrow window.")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                } else {
                    ForEach(Array(commissionLedger.prefix(15).enumerated()), id: \.offset) { _, row in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.string("title", fallback: row.string("name", fallback: "Referred Booking Commission")))
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(StaffTheme.ink)
                                Text(row.string("created_at", fallback: row.string("status", fallback: "Verified")))
                                    .font(.system(size: 10))
                                    .foregroundStyle(StaffTheme.textMuted)
                            }
                            Spacer()
                            let amt = row.double("amount", fallback: row.double("commission"))
                            Text(String(format: "+AED %.2f", amt))
                                .font(.caption.weight(.heavy))
                                .foregroundStyle(StaffTheme.emerald)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .padding(16)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18))
        }
    }

    private func generateQRCodeImage(from string: String) -> UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    private func loadRewardsDashboard() async {
        isLoading = true
        defer { isLoading = false }
        let uid = auth.user?.id ?? StaffSessionStore.shared.userId
        if promoCode.isEmpty {
            promoCode = StaffSessionStore.shared.activeReferralCode
        }

        if let res = try? await StaffAPIClient.shared.get("v1/universal/rewards/dashboard") {
            let d = res.dict("data") ?? res
            claimableBalance = d.double("claimable_balance", fallback: d.double("available_balance", fallback: d.double("rewards_balance")))
            promoWalletBalance = d.double("promo_wallet_balance", fallback: d.double("promo_balance", fallback: d.dict("promo_wallet")?.double("balance") ?? 0))
            pendingEscrow48h = d.double("pending_escrow_48h", fallback: d.double("pending_balance", fallback: d.double("escrow_balance")))
            totalPoolEarned = d.double("pool_earned", fallback: d.double("total_earned"))
            commissionEarned = d.double("affiliate_earned", fallback: d.double("commission_total"))
            invitesCount = d.int("invites_count", fallback: d.int("referrals_count", fallback: d.int("joined_count")))
            autoCompoundEnabled = d.bool("auto_compound")

            let pk = d.string("stripe_publishable_key", fallback: d.string("publishable_key"))
            if pk.hasPrefix("pk_") {
                _ = try? await StaffStripeService.shared.resolvePublishableKey(preferred: pk)
            }

            let code = d.string("vanity_code", fallback: d.string("referral_code", fallback: d.string("promo_code")))
            if !code.isEmpty {
                promoCode = code
                StaffSessionStore.shared.referralCode = code
            } else if uid > 0 && promoCode.isEmpty {
                promoCode = "LIPSLAY\(uid)"
            }

            let loadedPkgs = d.dictArray("packages").isEmpty ? d.dictArray("passes_catalog") : d.dictArray("packages")
            if !loadedPkgs.isEmpty { packages = loadedPkgs }

            activePasses = d.dictArray("active_passes").isEmpty ? d.dictArray("passes") : d.dictArray("active_passes")
            let loadedQuests = d.dictArray("quests").isEmpty ? d.dictArray("tiers") : d.dictArray("quests")
            if !loadedQuests.isEmpty { quests = loadedQuests }

            commissionLedger = d.dictArray("commissions").isEmpty ? d.dictArray("ledger") : d.dictArray("commissions")
            inviteLedger = d.dictArray("invites").isEmpty ? d.dictArray("referrals") : d.dictArray("invites")
        }
    }

    private func saveVanityCode() async {
        let cleaned = vanityDraft.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            .filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        guard cleaned.count >= 3 else { return }
        isSavingVanity = true
        defer { isSavingVanity = false }

        do {
            let res = try await StaffAPIClient.shared.post("v1/universal/growth/vanity-code", body: [
                "code": cleaned,
                "vanity_code": cleaned
            ])
            let saved = res.dict("data")?.string("code") ?? res.string("code", fallback: cleaned)
            promoCode = saved.isEmpty ? cleaned : saved
            StaffSessionStore.shared.referralCode = promoCode
            vanityDraft = ""
            banner = "Custom promo code \(promoCode) activated!"
        } catch {
            banner = (error as? StaffApiError)?.message ?? "Could not claim vanity code."
        }
    }
}

struct StaffRewardsClaimSheet: View {
    @Environment(\.dismiss) private var dismiss
    let claimableBalance: Double
    let onClaimed: (String) -> Void

    @State private var amountText = ""
    @State private var destination = "wallet"
    @State private var iban = ""
    @State private var isSubmitting = false
    @State private var errorMsg: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Claim Partner Milestone Rewards") {
                    HStack {
                        Text("Claimable Balance")
                        Spacer()
                        Text(String(format: "AED %.2f", claimableBalance))
                            .fontWeight(.bold)
                            .foregroundStyle(StaffTheme.emerald)
                    }
                    TextField("Amount to Claim (AED)", text: $amountText)
                        .keyboardType(.decimalPad)
                    Picker("Payout Destination", selection: $destination) {
                        Text("Instant Lipslay Wallet").tag("wallet")
                        Text("UAE Bank IBAN").tag("bank")
                    }
                    if destination == "bank" {
                        TextField("UAE IBAN (AE...)", text: $iban)
                            .textInputAutocapitalization(.characters)
                    }
                }
                if let err = errorMsg {
                    Section {
                        Text(err).foregroundStyle(.red).font(.caption)
                    }
                }
                Section {
                    Button {
                        Task { await submitClaim() }
                    } label: {
                        HStack {
                            Spacer()
                            Text(isSubmitting ? "Processing..." : "Claim Payout Now")
                                .fontWeight(.bold)
                            Spacer()
                        }
                    }
                    .disabled(amountText.trimmingCharacters(in: .whitespaces).isEmpty || isSubmitting)
                }
            }
            .navigationTitle("Claim Rewards")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                if claimableBalance > 0 {
                    amountText = String(format: "%.2f", claimableBalance)
                }
            }
        }
    }

    private func submitClaim() async {
        errorMsg = nil
        guard let amt = Double(amountText.trimmingCharacters(in: .whitespaces)), amt > 0 else {
            errorMsg = "Please enter a valid claim amount."
            return
        }
        guard amt <= claimableBalance else {
            errorMsg = String(format: "Amount exceeds your claimable balance (AED %.2f).", claimableBalance)
            return
        }
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            _ = try await StaffAPIClient.shared.post("v1/universal/rewards/claim", body: [
                "amount": amt,
                "destination": destination,
                "iban": iban.trimmingCharacters(in: .whitespacesAndNewlines)
            ])
            onClaimed(String(format: "AED %.2f rewards claimed to %@!", amt, destination == "wallet" ? "Wallet" : "Bank IBAN"))
            dismiss()
        } catch {
            errorMsg = (error as? StaffApiError)?.message ?? error.localizedDescription
        }
    }
}
