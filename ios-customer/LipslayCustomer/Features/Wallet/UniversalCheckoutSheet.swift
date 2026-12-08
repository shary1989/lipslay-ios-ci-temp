import SwiftUI
import UIKit
import WebKit

/// Payment modes supported by `UniversalCheckoutSheet` (`LOCK-163` Lipslay Wallet + Live Stripe Card parity).
enum UniversalCheckoutMode: String, Identifiable {
    case wallet = "wallet"
    case walletSplit = "wallet_split"
    case stripeCard = "stripe"

    var id: String { rawValue }
}

/// Result returned to the caller once `UniversalCheckoutSheet` completes payment or wallet funding.
struct UniversalCheckoutCompletion {
    let mode: UniversalCheckoutMode
    let totalAmount: Double
    let walletUsed: Double
    let cardCharged: Double
    let paymentIntentId: String?
    let sessionId: String?
    var paymentMethodId: String? = nil

    /// Effective backend `payment_method` value (`"wallet"` when wallet covers the order, `"stripe"` when direct card).
    var backendPaymentMethod: String {
        switch mode {
        case .wallet, .walletSplit:
            return "wallet"
        case .stripeCard:
            return "stripe"
        }
    }
}

// MARK: - Shared LOCK-163 Real-Time Inline Card Form State & View

struct InlineStripeCardFormState {
    var cardNumberFormatted: String = ""
    var expiryFormatted: String = ""
    var cvc: String = ""
    var cardholderName: String = ""
    var saveCardForFuture: Bool = true
    var selectedSavedCardId: String? = nil

    var rawDigits: String {
        cardNumberFormatted.filter(\.isNumber)
    }

    var isBlank: Bool {
        rawDigits.isEmpty
            && expiryFormatted.filter(\.isNumber).isEmpty
            && cvc.filter(\.isNumber).isEmpty
            && (selectedSavedCardId ?? "").isEmpty
    }

    var hasInlineEntry: Bool {
        !rawDigits.isEmpty || !expiryFormatted.isEmpty || !cvc.isEmpty
    }

    var detectedBrand: String {
        if rawDigits.hasPrefix("4") { return "VISA" }
        if let two = Int(rawDigits.prefix(2)), (51...55).contains(two) { return "MASTERCARD" }
        if let four = Int(rawDigits.prefix(4)), (2221...2720).contains(four) { return "MASTERCARD" }
        if rawDigits.hasPrefix("34") || rawDigits.hasPrefix("37") { return "AMEX" }
        return "CARD"
    }

    var parsedExpiry: (month: Int, year: Int)? {
        let digits = expiryFormatted.filter(\.isNumber)
        guard digits.count == 4 else { return nil }
        let m = Int(digits.prefix(2)) ?? 0
        let y = Int(digits.suffix(2)) ?? 0
        guard (1...12).contains(m) else { return nil }
        return (m, 2000 + y)
    }

    var validationError: String? {
        if let saved = selectedSavedCardId, !saved.isEmpty {
            return nil
        }
        guard (15...19).contains(rawDigits.count) else {
            return "Enter a valid 16-digit card number (or leave card fields blank to open Stripe PaymentSheet)."
        }
        guard let exp = parsedExpiry else {
            return "Enter card expiry in MM/YY format."
        }
        let nowYear = Calendar.current.component(.year, from: Date())
        let nowMonth = Calendar.current.component(.month, from: Date())
        if exp.year < nowYear || (exp.year == nowYear && exp.month < nowMonth) {
            return "This card has expired."
        }
        let cleanCvc = cvc.filter(\.isNumber)
        guard (3...4).contains(cleanCvc.count) else {
            return "Enter the 3 or 4 digit CVC / CVV code."
        }
        return nil
    }

    static func formatCardNumber(_ input: String) -> String {
        let digits = String(input.filter(\.isNumber).prefix(19))
        var groups: [String] = []
        var idx = digits.startIndex
        while idx < digits.endIndex {
            let next = digits.index(idx, offsetBy: 4, limitedBy: digits.endIndex) ?? digits.endIndex
            groups.append(String(digits[idx..<next]))
            idx = next
        }
        return groups.joined(separator: " ")
    }

    static func formatExpiry(_ input: String) -> String {
        let digits = String(input.filter(\.isNumber).prefix(4))
        if digits.count <= 2 {
            return digits
        }
        let mm = digits.prefix(2)
        let yy = digits.dropFirst(2)
        return "\(mm)/\(yy)"
    }
}

struct InlineStripeCardFormView: View {
    @Binding var cardState: InlineStripeCardFormState
    var savedCards: [SavedCardItem] = []
    var showSaveCardToggle: Bool = true
    var onOpenPaymentSheetFallback: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Live Debit / Credit Card", systemImage: "creditcard.and.123")
                    .font(.titleSmall)
                    .foregroundColor(LipslayPalette.ink)
                Spacer()
                Text("🔒 3DS Encrypted")
                    .font(.system(size: 10.5, weight: .heavy))
                    .foregroundColor(LipslayPalette.emerald)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(LipslayPalette.emerald.opacity(0.14))
                    .clipShape(Capsule())
            }

            if !savedCards.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Saved Cards")
                        .font(.labelSmall)
                        .foregroundColor(LipslayPalette.mute)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(savedCards) { card in
                                let isChosen = cardState.selectedSavedCardId == card.id
                                Button {
                                    if isChosen {
                                        cardState.selectedSavedCardId = nil
                                    } else {
                                        cardState.selectedSavedCardId = card.id
                                        cardState.cardNumberFormatted = ""
                                        cardState.expiryFormatted = ""
                                        cardState.cvc = ""
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: isChosen ? "checkmark.circle.fill" : "creditcard.fill")
                                            .font(.caption)
                                        Text(card.displayLabel)
                                            .font(.caption.weight(.bold))
                                        if !card.expiryLabel.isEmpty {
                                            Text(card.expiryLabel)
                                                .font(.caption2)
                                                .opacity(0.8)
                                        }
                                    }
                                    .foregroundColor(isChosen ? .white : LipslayPalette.ink)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(isChosen ? LipslayPalette.coral : LipslayPalette.pageBg)
                                    .clipShape(Capsule())
                                    .overlay(
                                        Capsule().stroke(isChosen ? LipslayPalette.coral : LipslayPalette.border, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            if (cardState.selectedSavedCardId ?? "").isEmpty {
                // Card Number (16 digits auto-spaced in 4s)
                HStack(spacing: 10) {
                    Image(systemName: "creditcard.fill")
                        .foregroundColor(LipslayPalette.coral)
                    TextField("Card Number (16 digits)", text: Binding(
                        get: { cardState.cardNumberFormatted },
                        set: { cardState.cardNumberFormatted = InlineStripeCardFormState.formatCardNumber($0) }
                    ))
                    .keyboardType(.numberPad)
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .foregroundColor(LipslayPalette.ink)

                    Text(cardState.detectedBrand)
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundColor(LipslayPalette.navBlue)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(LipslayPalette.navBlue.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                .padding(.horizontal, 12)
                .frame(height: 46)
                .background(LipslayPalette.pageBg)
                .overlay(RoundedRectangle(cornerRadius: Radius.xs).stroke(LipslayPalette.border, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: Radius.xs))

                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "calendar")
                            .font(.caption)
                            .foregroundColor(LipslayPalette.mute)
                        TextField("MM/YY", text: Binding(
                            get: { cardState.expiryFormatted },
                            set: { cardState.expiryFormatted = InlineStripeCardFormState.formatExpiry($0) }
                        ))
                        .keyboardType(.numberPad)
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .foregroundColor(LipslayPalette.ink)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(LipslayPalette.pageBg)
                    .overlay(RoundedRectangle(cornerRadius: Radius.xs).stroke(LipslayPalette.border, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.xs))

                    HStack(spacing: 6) {
                        Image(systemName: "lock.fill")
                            .font(.caption)
                            .foregroundColor(LipslayPalette.mute)
                        SecureField("CVC / CVV", text: Binding(
                            get: { cardState.cvc },
                            set: { cardState.cvc = String($0.filter(\.isNumber).prefix(4)) }
                        ))
                        .keyboardType(.numberPad)
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .foregroundColor(LipslayPalette.ink)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(LipslayPalette.pageBg)
                    .overlay(RoundedRectangle(cornerRadius: Radius.xs).stroke(LipslayPalette.border, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                }

                TextField("Cardholder Name (Optional)", text: $cardState.cardholderName)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .font(.bodySmall)
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(LipslayPalette.pageBg)
                    .overlay(RoundedRectangle(cornerRadius: Radius.xs).stroke(LipslayPalette.border, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.xs))

                if showSaveCardToggle {
                    Toggle(isOn: $cardState.saveCardForFuture) {
                        Text("Save card securely with Stripe for 1-tap future checkout")
                            .font(.caption)
                            .foregroundColor(LipslayPalette.mute)
                    }
                    .tint(LipslayPalette.emerald)
                }
            }

            if let fallbackAction = onOpenPaymentSheetFallback {
                Button(action: fallbackAction) {
                    HStack(spacing: 6) {
                        Image(systemName: "rectangle.portrait.and.arrow.right")
                            .font(.caption.weight(.bold))
                        Text("Open Stripe PaymentSheet")
                            .font(.caption.weight(.bold))
                        Spacer()
                        Text("Visa • Mastercard • Saved Cards")
                            .font(.system(size: 10))
                            .foregroundColor(LipslayPalette.mute)
                    }
                    .foregroundColor(LipslayPalette.navBlue)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(LipslayPalette.navBlue.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(LipslayPalette.surface2)
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .stroke(LipslayPalette.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }
}

// MARK: - Payment Success Celebration / Receipt Dialog

struct PaymentReceiptSummary: Identifiable {
    let id = UUID()
    let title: String
    let amountPaid: Double
    let currency: String
    let methodLabel: String
    let referenceId: String
    let walletBalanceAfter: Double
    let timestamp: String
}

struct PaymentCelebrationReceiptSheet: View {
    let receipt: PaymentReceiptSummary
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Spacer()

                ZStack {
                    Circle()
                        .fill(LipslayPalette.emerald.opacity(0.16))
                        .frame(width: 92, height: 92)
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 50))
                        .foregroundColor(LipslayPalette.emerald)
                }

                VStack(spacing: 6) {
                    Text("Payment Confirmed!")
                        .font(.headlineMedium)
                        .foregroundColor(LipslayPalette.ink)
                    Text(receipt.title)
                        .font(.bodyMedium)
                        .foregroundColor(LipslayPalette.mute)
                        .multilineTextAlignment(.center)
                }

                VStack(spacing: 12) {
                    receiptRow("Amount Paid", "\(receipt.currency) \(String(format: "%.2f", receipt.amountPaid))", bold: true)
                    Divider()
                    receiptRow("Payment Method", receipt.methodLabel)
                    receiptRow("Reference ID", receipt.referenceId)
                    receiptRow("Date & Time", receipt.timestamp)
                    receiptRow("Updated Wallet", "\(receipt.currency) \(String(format: "%.2f", receipt.walletBalanceAfter))")
                }
                .padding(18)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .padding(.horizontal, 20)

                Spacer()

                LipslayPrimaryButton(title: "Continue", icon: "checkmark.circle.fill") {
                    onDone()
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Payment Receipt")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }

    private func receiptRow(_ label: String, _ value: String, bold: Bool = false) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundColor(LipslayPalette.mute)
            Spacer()
            Text(value)
                .font(bold ? .titleMedium : .caption.weight(.semibold))
                .foregroundColor(bold ? LipslayPalette.emerald : LipslayPalette.ink)
        }
    }
}

// MARK: - UniversalCheckoutSheet (`LOCK-163` Lipslay Wallet + Inline Live Stripe Card + PaymentSheet + WKWebView)

struct UniversalCheckoutSheet: View {
    let title: String
    let subtitle: String?
    let totalAmount: Double
    let currency: String
    let purpose: String
    let allowWalletDirect: Bool
    let onSuccess: (UniversalCheckoutCompletion) -> Void
    var onCancel: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var walletVm = AppEnvironment.shared.wallet

    @State private var selectedMode: UniversalCheckoutMode = .stripeCard
    @State private var cardState = InlineStripeCardFormState()
    @State private var splitTopUpOverride: Double? = nil
    @State private var isRefreshingBalance = true
    @State private var isProcessing = false
    @State private var localError: String?
    @State private var activeWebCheckout: HostedWebCheckoutSession?
    @State private var pendingCardAmount: Double = 0
    @State private var pendingIntentId: String = ""
    @State private var celebrationReceipt: PaymentReceiptSummary?
    @State private var pendingCompletion: UniversalCheckoutCompletion?

    private let splitPresets: [Double] = [50, 100, 250, 500, 1000, 2500]
    private let api = AppEnvironment.shared.api

    init(
        title: String,
        subtitle: String? = nil,
        totalAmount: Double,
        currency: String = "AED",
        purpose: String = "universal_checkout",
        allowWalletDirect: Bool = true,
        onSuccess: @escaping (UniversalCheckoutCompletion) -> Void,
        onCancel: (() -> Void)? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.totalAmount = max(0, totalAmount)
        self.currency = currency
        self.purpose = purpose
        self.allowWalletDirect = allowWalletDirect
        self.onSuccess = onSuccess
        self.onCancel = onCancel
    }

    private var availableWallet: Double {
        max(0, walletVm.balance)
    }

    private var rawShortfall: Double {
        max(0, totalAmount - availableWallet)
    }

    private var exactShortfallCharge: Double {
        guard rawShortfall > 0 else { return 0 }
        return max(WalletViewModel.minTopUpAED, (rawShortfall * 100).rounded(.up) / 100)
    }

    private var shortfallTopUpCharge: Double {
        if let custom = splitTopUpOverride, custom >= exactShortfallCharge {
            return min(WalletViewModel.maxTopUpAED, custom)
        }
        return exactShortfallCharge
    }

    private var canPayFullWallet: Bool {
        allowWalletDirect && availableWallet >= totalAmount && totalAmount > 0
    }

    private var canPaySplit: Bool {
        allowWalletDirect && availableWallet > 0 && availableWallet < totalAmount
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    orderHeaderCard
                    liveWalletBanner

                    Text("Choose Payment Method")
                        .font(.titleMedium)
                        .foregroundColor(LipslayPalette.ink)

                    if allowWalletDirect {
                        walletOptionCard
                    }

                    if canPaySplit {
                        splitShortfallOptionCard
                    }

                    stripeDirectOptionCard

                    if selectedMode == .stripeCard || selectedMode == .walletSplit {
                        if selectedMode == .walletSplit {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Top-Up Preset (Min \(currency) \(Money.format(exactShortfallCharge)))")
                                    .font(.labelMedium)
                                    .foregroundColor(LipslayPalette.mute)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        let isExact = splitTopUpOverride == nil
                                        Button {
                                            splitTopUpOverride = nil
                                        } label: {
                                            Text("Exact \(currency) \(Money.format(exactShortfallCharge))")
                                                .font(.caption.weight(.bold))
                                                .foregroundColor(isExact ? .white : LipslayPalette.ink)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 8)
                                                .background(isExact ? LipslayPalette.coral : LipslayPalette.surface2)
                                                .clipShape(Capsule())
                                        }
                                        .buttonStyle(.plain)

                                        ForEach(splitPresets.filter { $0 >= exactShortfallCharge }, id: \.self) { preset in
                                            let active = splitTopUpOverride == preset
                                            Button {
                                                splitTopUpOverride = preset
                                            } label: {
                                                Text("\(currency) \(Int(preset))")
                                                    .font(.caption.weight(.bold))
                                                    .foregroundColor(active ? .white : LipslayPalette.ink)
                                                    .padding(.horizontal, 12)
                                                    .padding(.vertical, 8)
                                                    .background(active ? LipslayPalette.coral : LipslayPalette.surface2)
                                                    .clipShape(Capsule())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }

                        InlineStripeCardFormView(
                            cardState: $cardState,
                            savedCards: walletVm.savedCards,
                            showSaveCardToggle: true,
                            onOpenPaymentSheetFallback: {
                                Task { await executePayment(forcePaymentSheet: true) }
                            }
                        )
                    }

                    if let err = localError ?? walletVm.error {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(LipslayPalette.danger)
                            Text(err)
                                .font(.bodySmall)
                                .foregroundColor(LipslayPalette.danger)
                            Spacer()
                        }
                        .padding(12)
                        .background(LipslayPalette.danger.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    }

                    LipslayPrimaryButton(
                        title: ctaTitle,
                        icon: selectedMode == .wallet ? "wallet.pass.fill" : "lock.shield.fill",
                        enabled: !isProcessing && totalAmount > 0,
                        busy: isProcessing
                    ) {
                        Task { await executePayment(forcePaymentSheet: false) }
                    }

                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.caption)
                            .foregroundColor(LipslayPalette.emerald)
                        Text("LOCK-163 Verified • Lipslay Wallet + Stripe Live 3DS UAE")
                            .font(.caption2)
                            .foregroundColor(LipslayPalette.mute)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Instant Checkout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        onCancel?()
                        dismiss()
                    }
                    .disabled(isProcessing)
                }
            }
            .task {
                await refreshWalletAndSelectBestMode()
            }
            .fullScreenCover(item: $activeWebCheckout) { webSession in
                StripeCheckoutWebViewModal(
                    url: webSession.url,
                    initialSessionId: webSession.sessionId,
                    onSuccess: { resolvedSessionId in
                        activeWebCheckout = nil
                        Task {
                            await finalizeWebCheckout(
                                sessionId: resolvedSessionId ?? webSession.sessionId,
                                intentId: pendingIntentId,
                                chargedAmount: pendingCardAmount
                            )
                        }
                    },
                    onCancel: {
                        activeWebCheckout = nil
                        isProcessing = false
                        localError = "Checkout was cancelled before completion."
                    }
                )
            }
            .sheet(item: $celebrationReceipt) { receipt in
                PaymentCelebrationReceiptSheet(receipt: receipt) {
                    celebrationReceipt = nil
                    if let comp = pendingCompletion {
                        pendingCompletion = nil
                        dismiss()
                        onSuccess(comp)
                    }
                }
            }
        }
        .presentationDetents([.large])
    }

    // MARK: - Subviews

    private var orderHeaderCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.titleMedium)
                        .foregroundColor(.white)
                    if let subtitle = subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.bodySmall)
                            .foregroundColor(.white.opacity(0.82))
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("TOTAL DUE")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundColor(LipslayPalette.luxeGoldChampagne)
                    Text("\(currency) \(Money.format(totalAmount))")
                        .font(.system(size: 24, weight: .heavy, design: .rounded))
                        .foregroundColor(.white)
                }
            }
        }
        .padding(18)
        .background(LipslayGradients.heroNavy)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private var liveWalletBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "wallet.pass.fill")
                .font(.title3)
                .foregroundColor(LipslayPalette.emerald)
                .frame(width: 38, height: 38)
                .background(LipslayPalette.emerald.opacity(0.14))
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text("👛 Lipslay Wallet Balance")
                    .font(.labelMedium)
                    .foregroundColor(LipslayPalette.mute)
                HStack(spacing: 8) {
                    Text("\(currency) \(String(format: "%.2f", availableWallet))")
                        .font(.titleMedium)
                        .foregroundColor(LipslayPalette.ink)
                    if walletVm.bonusBalance > 0 {
                        Text("+\(currency) \(Money.format(walletVm.bonusBalance)) Promo")
                            .font(.labelSmall)
                            .foregroundColor(LipslayPalette.emerald)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(LipslayPalette.emerald.opacity(0.12))
                            .clipShape(Capsule())
                    }
                }
            }
            Spacer()
            if isRefreshingBalance {
                ProgressView().scaleEffect(0.85)
            } else {
                Button {
                    Task { await refreshWalletAndSelectBestMode() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(LipslayPalette.navBlue)
                }
            }
        }
        .padding(14)
        .background(LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private var walletOptionCard: some View {
        let selected = selectedMode == .wallet
        return Button {
            if canPayFullWallet {
                selectedMode = .wallet
            } else if canPaySplit {
                selectedMode = .walletSplit
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "wallet.pass.fill")
                    .font(.title2)
                    .foregroundColor(canPayFullWallet ? LipslayPalette.emerald : LipslayPalette.mute)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("👛 Pay with Lipslay Wallet")
                            .font(.titleSmall)
                            .foregroundColor(canPayFullWallet ? LipslayPalette.ink : LipslayPalette.mute)
                        if canPayFullWallet {
                            Text("INSTANT")
                                .font(.system(size: 9, weight: .heavy))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(LipslayPalette.emerald.opacity(0.16))
                                .foregroundColor(LipslayPalette.emerald)
                                .clipShape(Capsule())
                        }
                    }
                    if canPayFullWallet {
                        Text("Remaining after payment: \(currency) \(String(format: "%.2f", availableWallet - totalAmount))")
                            .font(.bodySmall)
                            .foregroundColor(LipslayPalette.mute)
                    } else {
                        Text("Shortfall of \(currency) \(String(format: "%.2f", rawShortfall)) — choose Wallet + Card Split or Live Card")
                            .font(.bodySmall)
                            .foregroundColor(LipslayPalette.amber)
                    }
                }
                Spacer()
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundColor(selected ? LipslayPalette.coral : LipslayPalette.subtle)
            }
            .padding(14)
            .background(LipslayPalette.surface2)
            .overlay(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .stroke(selected ? LipslayPalette.coral : LipslayPalette.border, lineWidth: selected ? 1.8 : 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .opacity(canPayFullWallet ? 1.0 : 0.72)
        }
        .buttonStyle(.plain)
        .disabled(!canPayFullWallet)
    }

    private var splitShortfallOptionCard: some View {
        let selected = selectedMode == .walletSplit
        let extraCredit = max(0, shortfallTopUpCharge - rawShortfall)
        return Button {
            selectedMode = .walletSplit
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.title3.weight(.bold))
                    .foregroundColor(LipslayPalette.coral)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text("Wallet + Live Card Split")
                            .font(.titleSmall)
                            .foregroundColor(LipslayPalette.ink)
                        Text("SMART SPLIT")
                            .font(.system(size: 9, weight: .heavy))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(LipslayPalette.coral.opacity(0.15))
                            .foregroundColor(LipslayPalette.coral)
                            .clipShape(Capsule())
                    }
                    Text("Use \(currency) \(String(format: "%.2f", availableWallet)) Wallet + \(currency) \(String(format: "%.2f", shortfallTopUpCharge)) Card top-up")
                        .font(.bodySmall)
                        .foregroundColor(LipslayPalette.mute)
                    if extraCredit > 0.01 {
                        Text("+\(currency) \(String(format: "%.2f", extraCredit)) stays in your Lipslay Wallet.")
                            .font(.caption2)
                            .foregroundColor(LipslayPalette.emerald)
                    }
                }
                Spacer()
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundColor(selected ? LipslayPalette.coral : LipslayPalette.subtle)
            }
            .padding(14)
            .background(LipslayPalette.surface2)
            .overlay(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .stroke(selected ? LipslayPalette.coral : LipslayPalette.border, lineWidth: selected ? 1.8 : 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var stripeDirectOptionCard: some View {
        let selected = selectedMode == .stripeCard
        return Button {
            selectedMode = .stripeCard
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "creditcard.fill")
                    .font(.title3)
                    .foregroundColor(LipslayPalette.navBlue)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Live Stripe Card (Inline 3DS / PaymentSheet)")
                        .font(.titleSmall)
                        .foregroundColor(LipslayPalette.ink)
                    Text("Pay full \(currency) \(Money.format(totalAmount)) via Visa or Mastercard")
                        .font(.bodySmall)
                        .foregroundColor(LipslayPalette.mute)
                }
                Spacer()
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundColor(selected ? LipslayPalette.coral : LipslayPalette.subtle)
            }
            .padding(14)
            .background(LipslayPalette.surface2)
            .overlay(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .stroke(selected ? LipslayPalette.coral : LipslayPalette.border, lineWidth: selected ? 1.8 : 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var ctaTitle: String {
        switch selectedMode {
        case .wallet:
            return "👛 Pay \(currency) \(Money.format(totalAmount)) with Lipslay Wallet"
        case .walletSplit:
            return cardState.isBlank
                ? "Open Stripe PaymentSheet (\(currency) \(Money.format(shortfallTopUpCharge)))"
                : "Pay \(currency) \(Money.format(shortfallTopUpCharge)) Card & Complete"
        case .stripeCard:
            return cardState.isBlank
                ? "Open Stripe PaymentSheet (\(currency) \(Money.format(totalAmount)))"
                : "Pay \(currency) \(Money.format(totalAmount)) Now (3DS)"
        }
    }

    // MARK: - Payment Execution

    private func refreshWalletAndSelectBestMode() async {
        isRefreshingBalance = true
        defer { isRefreshingBalance = false }

        await walletVm.fetchBalance()
        await walletVm.fetchSavedCards()

        if canPayFullWallet {
            selectedMode = .wallet
        } else if canPaySplit {
            selectedMode = .walletSplit
        } else {
            selectedMode = .stripeCard
        }
    }

    private func executePayment(forcePaymentSheet: Bool) async {
        localError = nil
        walletVm.error = nil

        switch selectedMode {
        case .wallet:
            guard canPayFullWallet else {
                localError = "Insufficient wallet balance. Choose Wallet + Card Split or Live Stripe Card."
                return
            }
            let comp = UniversalCheckoutCompletion(
                mode: .wallet,
                totalAmount: totalAmount,
                walletUsed: totalAmount,
                cardCharged: 0,
                paymentIntentId: nil,
                sessionId: nil
            )
            presentCelebrationAndComplete(
                completion: comp,
                methodLabel: "Lipslay Wallet",
                reference: "WAL-\(Int(Date().timeIntervalSince1970))",
                walletAfter: max(0, availableWallet - totalAmount)
            )

        case .walletSplit:
            await runStripeFlow(
                chargeAmount: shortfallTopUpCharge,
                mode: .walletSplit,
                forcePaymentSheet: forcePaymentSheet
            )

        case .stripeCard:
            let charge = max(WalletViewModel.minTopUpAED, totalAmount)
            await runStripeFlow(
                chargeAmount: charge,
                mode: .stripeCard,
                forcePaymentSheet: forcePaymentSheet
            )
        }
    }

    private func runStripeFlow(
        chargeAmount: Double,
        mode: UniversalCheckoutMode,
        forcePaymentSheet: Bool
    ) async {
        let useInlineCard = !forcePaymentSheet && !cardState.isBlank
        if useInlineCard, let err = cardState.validationError {
            localError = err
            return
        }

        isProcessing = true
        let intentPurpose = mode == .walletSplit ? "wallet_shortfall_topup" : purpose

        // Resolve `pm_...` if customer picked a Saved Card
        let savedPmId = (!forcePaymentSheet) ? cardState.selectedSavedCardId : nil

        guard let intent = await walletVm.createTopUpIntent(
            amount: chargeAmount,
            purpose: intentPurpose,
            paymentMethodId: savedPmId,
            saveCard: cardState.saveCardForFuture
        ) else {
            localError = walletVm.error ?? "Unable to initialize live Stripe checkout."
            isProcessing = false
            return
        }

        pendingCardAmount = chargeAmount
        pendingIntentId = intent.paymentIntentId

        // Case A: Direct saved-card completion with no clientSecret required
        if intent.clientSecret.isEmpty && intent.checkoutUrl == nil && !intent.paymentIntentId.isEmpty {
            await confirmPostStripe(intentId: intent.paymentIntentId, sessionId: intent.sessionId, amount: chargeAmount, mode: mode)
            isProcessing = false
            let comp = UniversalCheckoutCompletion(
                mode: mode,
                totalAmount: totalAmount,
                walletUsed: mode == .walletSplit ? availableWallet : 0,
                cardCharged: chargeAmount,
                paymentIntentId: intent.paymentIntentId,
                sessionId: intent.sessionId,
                paymentMethodId: savedPmId
            )
            presentCelebrationAndComplete(
                completion: comp,
                methodLabel: "Saved Stripe Card",
                reference: intent.paymentIntentId,
                walletAfter: walletVm.balance
            )
            return
        }

        // Case B: Inline Real-Time Card Details or Saved Card 3DS confirmation
        if useInlineCard && !intent.clientSecret.isEmpty {
            do {
                let confirmedPi: String
                if let savedPm = savedPmId, !savedPm.isEmpty {
                    confirmedPi = try await StripeService.shared.confirmPaymentIntentWithMethodId(
                        clientSecret: intent.clientSecret,
                        paymentMethodId: savedPm,
                        publishableKey: intent.publishableKey
                    )
                } else {
                    guard let exp = cardState.parsedExpiry else {
                        localError = "Invalid expiry date."
                        isProcessing = false
                        return
                    }
                    confirmedPi = try await StripeService.shared.confirmInlineCardPayment(
                        clientSecret: intent.clientSecret,
                        number: cardState.rawDigits,
                        expMonth: exp.month,
                        expYear: exp.year,
                        cvc: cardState.cvc,
                        cardholderName: cardState.cardholderName,
                        publishableKey: intent.publishableKey
                    )
                }

                let finalPi = confirmedPi.isEmpty ? intent.paymentIntentId : confirmedPi
                await confirmPostStripe(intentId: finalPi, sessionId: intent.sessionId, amount: chargeAmount, mode: mode)
                if cardState.saveCardForFuture {
                    await walletVm.fetchSavedCards()
                }
                isProcessing = false

                let comp = UniversalCheckoutCompletion(
                    mode: mode,
                    totalAmount: totalAmount,
                    walletUsed: mode == .walletSplit ? availableWallet : 0,
                    cardCharged: chargeAmount,
                    paymentIntentId: finalPi.isEmpty ? nil : finalPi,
                    sessionId: intent.sessionId,
                    paymentMethodId: savedPmId
                )
                presentCelebrationAndComplete(
                    completion: comp,
                    methodLabel: mode == .walletSplit ? "Wallet + Live Stripe 3DS" : "Live Stripe Card (3DS)",
                    reference: finalPi.isEmpty ? "STR-\(Int(Date().timeIntervalSince1970))" : finalPi,
                    walletAfter: walletVm.balance
                )
            } catch {
                localError = (error as? ApiError)?.message ?? error.localizedDescription
                isProcessing = false
            }
            return
        }

        // Case C: Stripe PaymentSheet when inline card fields are empty (or explicitly requested)
        if !intent.clientSecret.isEmpty {
            guard let presenter = StripeService.topViewController() else {
                localError = "Unable to present Stripe PaymentSheet right now."
                isProcessing = false
                return
            }
            let completed = await StripeService.shared.presentPayment(
                presenting: presenter,
                clientSecret: intent.clientSecret,
                publishableKey: intent.publishableKey,
                customerId: intent.customerId,
                ephemeralKey: intent.ephemeralKey
            )
            guard completed else {
                localError = "Payment was cancelled or did not complete."
                isProcessing = false
                return
            }

            await confirmPostStripe(intentId: intent.paymentIntentId, sessionId: intent.sessionId, amount: chargeAmount, mode: mode)
            isProcessing = false

            let comp = UniversalCheckoutCompletion(
                mode: mode,
                totalAmount: totalAmount,
                walletUsed: mode == .walletSplit ? availableWallet : 0,
                cardCharged: chargeAmount,
                paymentIntentId: intent.paymentIntentId.isEmpty ? nil : intent.paymentIntentId,
                sessionId: intent.sessionId
            )
            presentCelebrationAndComplete(
                completion: comp,
                methodLabel: "Stripe PaymentSheet",
                reference: intent.paymentIntentId.isEmpty ? "STR-PS" : intent.paymentIntentId,
                walletAfter: walletVm.balance
            )
            return
        }

        // Case D: Hosted `checkout_url` fallback via `StripeCheckoutWebViewModal`
        if let urlStr = intent.checkoutUrl, let url = URL(string: urlStr) {
            activeWebCheckout = HostedWebCheckoutSession(url: url, sessionId: intent.sessionId)
            return
        }

        localError = "Stripe checkout details were incomplete."
        isProcessing = false
    }

    private func confirmPostStripe(intentId: String, sessionId: String?, amount: Double, mode: UniversalCheckoutMode) async {
        await walletVm.confirmTopUp(intentId: intentId, sessionId: sessionId, amount: amount)
    }

    private func finalizeWebCheckout(sessionId: String?, intentId: String, chargedAmount: Double) async {
        await walletVm.confirmTopUp(intentId: intentId, sessionId: sessionId, amount: chargedAmount)
        isProcessing = false

        let comp = UniversalCheckoutCompletion(
            mode: selectedMode,
            totalAmount: totalAmount,
            walletUsed: selectedMode == .walletSplit ? max(0, totalAmount - chargedAmount) : 0,
            cardCharged: chargedAmount,
            paymentIntentId: intentId.isEmpty ? nil : intentId,
            sessionId: sessionId
        )
        presentCelebrationAndComplete(
            completion: comp,
            methodLabel: "Stripe 3DS Checkout",
            reference: sessionId ?? (intentId.isEmpty ? "STR-WEB" : intentId),
            walletAfter: walletVm.balance
        )
    }

    private func presentCelebrationAndComplete(
        completion: UniversalCheckoutCompletion,
        methodLabel: String,
        reference: String,
        walletAfter: Double
    ) {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd MMM yyyy, h:mm a"
        pendingCompletion = completion
        celebrationReceipt = PaymentReceiptSummary(
            title: title,
            amountPaid: totalAmount,
            currency: currency,
            methodLabel: methodLabel,
            referenceId: reference,
            walletBalanceAfter: walletAfter,
            timestamp: formatter.string(from: Date())
        )
    }
}

private struct HostedWebCheckoutSession: Identifiable {
    let id = UUID()
    let url: URL
    let sessionId: String?
}

// MARK: - Embedded 3DS / Stripe Hosted Checkout WebView Modal

struct StripeCheckoutWebViewModal: View {
    let url: URL
    var initialSessionId: String? = nil
    let onSuccess: (String?) -> Void
    let onCancel: () -> Void

    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                StripeHostedWebViewRepresentable(
                    url: url,
                    initialSessionId: initialSessionId,
                    isLoading: $isLoading,
                    onSuccess: onSuccess,
                    onCancel: onCancel
                )
                .ignoresSafeArea(edges: .bottom)

                if isLoading {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(LipslayPalette.coral)
                }
            }
            .navigationTitle("Secure Stripe Checkout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        onCancel()
                    }
                }
            }
        }
    }
}

private struct StripeHostedWebViewRepresentable: UIViewRepresentable {
    let url: URL
    let initialSessionId: String?
    @Binding var isLoading: Bool
    let onSuccess: (String?) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            initialSessionId: initialSessionId,
            isLoading: $isLoading,
            onSuccess: onSuccess,
            onCancel: onCancel
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.preferences.javaScriptCanOpenWindowsAutomatically = true
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let initialSessionId: String?
        @Binding private var isLoading: Bool
        private let onSuccess: (String?) -> Void
        private let onCancel: () -> Void
        private var finished = false

        init(
            initialSessionId: String?,
            isLoading: Binding<Bool>,
            onSuccess: @escaping (String?) -> Void,
            onCancel: @escaping () -> Void
        ) {
            self.initialSessionId = initialSessionId
            self._isLoading = isLoading
            self.onSuccess = onSuccess
            self.onCancel = onCancel
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            isLoading = true
            inspectURL(webView.url)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading = false
            inspectURL(webView.url)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            if let targetURL = navigationAction.request.url, inspectURL(targetURL) {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        @discardableResult
        private func inspectURL(_ candidate: URL?) -> Bool {
            guard !finished, let candidate = candidate else { return false }
            let raw = candidate.absoluteString.lowercased()
            let comps = URLComponents(url: candidate, resolvingAgainstBaseURL: false)
            let queryItems = comps?.queryItems ?? []

            let stripeStatus = queryItems.first(where: { $0.name.lowercased() == "stripe_status" })?.value?.lowercased()
            let paymentStatus = queryItems.first(where: { $0.name.lowercased() == "payment_status" })?.value?.lowercased()
            let resolvedSession = queryItems.first(where: {
                let n = $0.name.lowercased()
                return n == "session_id" || n == "checkout_session_id"
            })?.value ?? initialSessionId

            if stripeStatus == "success"
                || paymentStatus == "paid"
                || raw.contains("stripe_status=success")
                || raw.contains("/payment/success")
                || (raw.hasPrefix("lipslay://stripe-redirect") && !raw.contains("cancel")) {
                finished = true
                DispatchQueue.main.async { [onSuccess] in
                    onSuccess(resolvedSession)
                }
                return true
            }

            if stripeStatus == "cancel"
                || stripeStatus == "cancelled"
                || raw.contains("stripe_status=cancel")
                || raw.contains("/payment/cancel") {
                finished = true
                DispatchQueue.main.async { [onCancel] in
                    onCancel()
                }
                return true
            }

            return false
        }
    }
}
