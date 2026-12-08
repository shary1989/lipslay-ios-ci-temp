import SwiftUI
import UIKit

/// `LOCK-163` Live Stripe Wallet Top-Up Sheet:
///  - Quick preset chips (`AED 50 / 100 / 250 / 500 / 1000 / 2500`) + Custom `AED 10 – 50,000`
///  - Real-Time Inline Card Form (`Card Number (16 digits)` auto-spaced in 4s, `MM/YY`, `CVC / CVV`,
///    `Cardholder Name (Optional)`, `"🔒 3DS Encrypted"`, Saved Card selector)
///  - `"Open Stripe PaymentSheet"` fallback when inline card fields are blank
///  - Embedded 3DS `StripeCheckoutWebViewModal` fallback + Payment Celebration Receipt Dialog!
struct TopUpSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var vm = AppEnvironment.shared.wallet

    @State private var selectedAmount: Double
    @State private var customAmountText: String
    @State private var cardState = InlineStripeCardFormState()
    @State private var busy = false
    @State private var localError: String?
    @State private var webCheckout: TopUpWebTarget?
    @State private var celebrationReceipt: PaymentReceiptSummary?

    private let presets: [Double] = [50, 100, 250, 500, 1000, 2500]

    init(initialAmount: Double = 100) {
        let clamped = max(10, min(50_000, initialAmount))
        self._selectedAmount = State(initialValue: clamped)
        self._customAmountText = State(initialValue: String(format: "%.0f", clamped))
    }

    private var resolvedAmount: Double {
        let cleaned = customAmountText
            .replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Double(cleaned) ?? selectedAmount
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Add Funds to Lipslay Wallet")
                            .font(.headlineSmall)
                            .foregroundColor(LipslayPalette.ink)
                        Text("Instant live recharge via Visa or Mastercard (AED 10 – AED 50,000 • Zero top-up fee).")
                            .font(.bodySmall)
                            .foregroundColor(LipslayPalette.mute)
                    }

                    // Custom Amount Input
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Top-Up Amount (AED 10 – AED 50,000)")
                            .font(.labelLarge)
                            .foregroundColor(LipslayPalette.ink)
                        HStack(spacing: 10) {
                            Text(vm.currency)
                                .font(.titleMedium)
                                .foregroundColor(LipslayPalette.coral)
                            TextField("100", text: $customAmountText)
                                .keyboardType(.decimalPad)
                                .font(.system(size: 24, weight: .bold, design: .rounded))
                                .foregroundColor(LipslayPalette.ink)
                                .onChange(of: customAmountText) { _, newValue in
                                    localError = nil
                                    if let v = Double(newValue.trimmingCharacters(in: .whitespacesAndNewlines)), v > 0 {
                                        selectedAmount = v
                                    }
                                }
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 56)
                        .background(LipslayPalette.surface2)
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                .stroke(LipslayPalette.border, lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    }

                    // Quick Presets (`AED 50 / 100 / 250 / 500 / 1000 / 2500`)
                    Text("Quick Select")
                        .font(.labelLarge)
                        .foregroundColor(LipslayPalette.mute)

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(presets, id: \.self) { amount in
                            let isSelected = abs(resolvedAmount - amount) < 0.01
                            Button {
                                selectedAmount = amount
                                customAmountText = "\(Int(amount))"
                                localError = nil
                            } label: {
                                Text("AED \(Int(amount))")
                                    .font(.titleSmall)
                                    .foregroundColor(isSelected ? .white : LipslayPalette.ink)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 46)
                                    .background(isSelected ? LipslayPalette.coral : LipslayPalette.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    // Real-Time Inline Card Form + Saved Cards + Open Stripe PaymentSheet Fallback
                    InlineStripeCardFormView(
                        cardState: $cardState,
                        savedCards: vm.savedCards,
                        showSaveCardToggle: true,
                        onOpenPaymentSheetFallback: {
                            topUp(resolvedAmount, forcePaymentSheet: true)
                        }
                    )

                    if let err = localError ?? vm.error {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .foregroundColor(LipslayPalette.danger)
                            Text(err)
                                .font(.bodySmall)
                                .foregroundColor(LipslayPalette.danger)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LipslayPalette.danger.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    }

                    LipslayPrimaryButton(
                        title: cardState.isBlank
                            ? "Open Stripe PaymentSheet • \(vm.currency) \(Money.format(max(0, resolvedAmount)))"
                            : "Top Up \(vm.currency) \(Money.format(max(0, resolvedAmount))) Now",
                        icon: "lock.shield.fill",
                        enabled: !busy,
                        busy: busy
                    ) {
                        topUp(resolvedAmount, forcePaymentSheet: false)
                    }

                    HStack(spacing: 6) {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundColor(LipslayPalette.emerald)
                        Text("🔒 3DS Encrypted • Secured by Stripe Live UAE • Instant Wallet Credit")
                            .font(.caption2)
                            .foregroundColor(LipslayPalette.mute)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Wallet Top-Up")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(busy)
                }
            }
            .task {
                await vm.fetchSavedCards()
            }
            .fullScreenCover(item: $webCheckout) { target in
                StripeCheckoutWebViewModal(
                    url: target.url,
                    initialSessionId: target.sessionId,
                    onSuccess: { resolvedSid in
                        webCheckout = nil
                        Task {
                            busy = true
                            await vm.confirmTopUp(
                                intentId: target.paymentIntentId,
                                sessionId: resolvedSid ?? target.sessionId,
                                amount: target.amount
                            )
                            busy = false
                            presentSuccessReceipt(
                                amount: target.amount,
                                methodLabel: "Stripe 3DS Checkout",
                                reference: resolvedSid ?? target.paymentIntentId
                            )
                        }
                    },
                    onCancel: {
                        webCheckout = nil
                        busy = false
                        localError = "Card top-up was cancelled."
                    }
                )
            }
            .sheet(item: $celebrationReceipt) { receipt in
                PaymentCelebrationReceiptSheet(receipt: receipt) {
                    celebrationReceipt = nil
                    dismiss()
                }
            }
        }
        .presentationDetents([.large])
    }

    private func topUp(_ amount: Double, forcePaymentSheet: Bool) {
        localError = nil
        vm.error = nil
        if let validationErr = vm.validateTopUpAmount(amount) {
            localError = validationErr
            return
        }

        let useInline = !forcePaymentSheet && !cardState.isBlank
        if useInline, let cardErr = cardState.validationError {
            localError = cardErr
            return
        }

        Task {
            busy = true
            let savedPmId = (!forcePaymentSheet) ? cardState.selectedSavedCardId : nil

            guard let intent = await vm.createTopUpIntent(
                amount: amount,
                purpose: "wallet_topup",
                paymentMethodId: savedPmId,
                saveCard: cardState.saveCardForFuture
            ) else {
                busy = false
                return
            }

            // Direct saved card completion
            if intent.clientSecret.isEmpty && intent.checkoutUrl == nil && !intent.paymentIntentId.isEmpty {
                await vm.confirmTopUp(intentId: intent.paymentIntentId, sessionId: intent.sessionId, amount: amount)
                busy = false
                presentSuccessReceipt(amount: amount, methodLabel: "Saved Stripe Card", reference: intent.paymentIntentId)
                return
            }

            // Inline 3DS Card Confirmation
            if useInline && !intent.clientSecret.isEmpty {
                do {
                    let resolvedPi: String
                    if let savedPm = savedPmId, !savedPm.isEmpty {
                        resolvedPi = try await StripeService.shared.confirmPaymentIntentWithMethodId(
                            clientSecret: intent.clientSecret,
                            paymentMethodId: savedPm,
                            publishableKey: intent.publishableKey
                        )
                    } else {
                        guard let exp = cardState.parsedExpiry else {
                            localError = "Invalid card expiry MM/YY."
                            busy = false
                            return
                        }
                        resolvedPi = try await StripeService.shared.confirmInlineCardPayment(
                            clientSecret: intent.clientSecret,
                            number: cardState.rawDigits,
                            expMonth: exp.month,
                            expYear: exp.year,
                            cvc: cardState.cvc,
                            cardholderName: cardState.cardholderName,
                            publishableKey: intent.publishableKey
                        )
                    }
                    let finalPi = resolvedPi.isEmpty ? intent.paymentIntentId : resolvedPi
                    await vm.confirmTopUp(intentId: finalPi, sessionId: intent.sessionId, amount: amount)
                    if cardState.saveCardForFuture {
                        await vm.fetchSavedCards()
                    }
                    busy = false
                    presentSuccessReceipt(amount: amount, methodLabel: "Live Stripe Card (3DS)", reference: finalPi)
                } catch {
                    localError = (error as? ApiError)?.message ?? error.localizedDescription
                    busy = false
                }
                return
            }

            // Stripe PaymentSheet Fallback
            if !intent.clientSecret.isEmpty {
                guard let presenter = StripeService.topViewController() else {
                    localError = "Unable to present Stripe PaymentSheet."
                    busy = false
                    return
                }
                let ok = await StripeService.shared.presentPayment(
                    presenting: presenter,
                    clientSecret: intent.clientSecret,
                    publishableKey: intent.publishableKey,
                    customerId: intent.customerId,
                    ephemeralKey: intent.ephemeralKey
                )
                if ok {
                    await vm.confirmTopUp(intentId: intent.paymentIntentId, sessionId: intent.sessionId, amount: amount)
                    busy = false
                    presentSuccessReceipt(amount: amount, methodLabel: "Stripe PaymentSheet", reference: intent.paymentIntentId)
                } else {
                    busy = false
                    localError = "Payment was cancelled before completion."
                }
                return
            }

            // Embedded WKWebView Checkout Session Fallback
            if let urlStr = intent.checkoutUrl, let url = URL(string: urlStr) {
                webCheckout = TopUpWebTarget(
                    url: url,
                    paymentIntentId: intent.paymentIntentId,
                    sessionId: intent.sessionId,
                    amount: amount
                )
                return
            }

            busy = false
            localError = "Stripe live payment session could not be started."
        }
    }

    private func presentSuccessReceipt(amount: Double, methodLabel: String, reference: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd MMM yyyy, h:mm a"
        celebrationReceipt = PaymentReceiptSummary(
            title: "Lipslay Wallet Top-Up",
            amountPaid: amount,
            currency: vm.currency,
            methodLabel: methodLabel,
            referenceId: reference.isEmpty ? "TOPUP-\(Int(Date().timeIntervalSince1970))" : reference,
            walletBalanceAfter: vm.balance,
            timestamp: formatter.string(from: Date())
        )
    }
}

private struct TopUpWebTarget: Identifiable {
    let id = UUID()
    let url: URL
    let paymentIntentId: String
    let sessionId: String?
    let amount: Double
}
