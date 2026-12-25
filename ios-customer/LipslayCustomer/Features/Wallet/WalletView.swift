import SwiftUI
import UIKit

/// Wallet screen (`LOCK-163` parity with `WalletScreens.kt`):
///  - Cash Balance + `PROMO CREDIT` + `PENDING ESCROW` hero card
///  - Loyalty Points Gem Bar (`loyaltyPoints` & `loyaltyTierLabel`)
///  - Saved Cards section (`GET /account/payment-methods` + `POST /account/setup-intent` Add Card sheet)
///  - Live Pusher wallet balance sync + paginated `/v1/mobile/wallet/statement` ledger
///  - Tappable `LedgerRow` opening `WalletTransactionReceiptSheet`!
struct WalletView: View {
    @ObservedObject private var vm = AppEnvironment.shared.wallet
    @State private var showTopUp = false
    @State private var showSendSheet = false
    @State private var showRedeemSheet = false
    @State private var showPowerPass = false
    @State private var showAddCardSheet = false
    @State private var selectedReceiptEntry: WalletLedgerEntry?
    @State private var ledgerFilter: String = "all" // "all", "credit", "debit"

    @State private var recipientInput = ""
    @State private var sendAmountInput = ""
    @State private var sendNoteInput = ""
    @State private var voucherCodeInput = ""

    private var filteredStatement: [WalletLedgerEntry] {
        switch ledgerFilter {
        case "credit":
            return vm.statement.filter { $0.isCredit }
        case "debit":
            return vm.statement.filter { !$0.isCredit }
        default:
            return vm.statement
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                LipslayBackBar(title: "Lipslay Wallet")
                if let giftEntry = vm.unseenGiftBannerEntry {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(LipslayPalette.luxeGold.opacity(0.22))
                                .frame(width: 40, height: 40)
                            Image(systemName: "gift.fill")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundColor(LipslayPalette.offerPriceGold)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("New Gift Credit Added!")
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundColor(LipslayPalette.ink)
                            Text("+\(giftEntry.currency) \(Money.format(giftEntry.amount)) • \(giftEntry.reference ?? "Lipslay Gift Wallet")")
                                .font(.caption)
                                .foregroundColor(LipslayPalette.mute)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button {
                            selectedReceiptEntry = giftEntry
                            vm.dismissUnseenGiftBanner()
                        } label: {
                            Text("Receipt")
                                .font(.caption.weight(.bold))
                                .foregroundColor(LipslayPalette.atelierOnGold)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(LipslayGradients.champagneGold)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            vm.dismissUnseenGiftBanner()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(LipslayPalette.mute)
                                .frame(width: 26, height: 26)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Dismiss gift credit banner")
                    }
                    .padding(12)
                    .background(LipslayPalette.surface2)
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                            .stroke(LipslayPalette.luxeGold.opacity(0.45), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .padding(.horizontal, 20)
                }
                balanceCard
                loyaltyGemBar
                savedCardsSection

                if let err = vm.error, !err.isEmpty {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundColor(LipslayPalette.danger)
                        Text(err).font(.bodySmall).foregroundColor(LipslayPalette.danger)
                        Spacer()
                        Button {
                            vm.error = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2)
                                .foregroundColor(LipslayPalette.mute)
                        }
                    }
                    .padding(12)
                    .background(LipslayPalette.danger.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                    .padding(.horizontal, 20)
                }

                if let msg = vm.successMessage {
                    HStack {
                        Image(systemName: "checkmark.seal.fill").foregroundColor(LipslayPalette.emerald)
                        Text(msg).font(.bodySmall).foregroundColor(LipslayPalette.ink)
                        Spacer()
                        Button {
                            vm.successMessage = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2)
                                .foregroundColor(LipslayPalette.mute)
                        }
                    }
                    .padding(12)
                    .background(LipslayPalette.emerald.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                    .padding(.horizontal, 20)
                }

                // Quick Wallet Actions Row
                HStack(spacing: 10) {
                    walletActionTile(icon: "plus.circle.fill", title: "Top Up", color: LipslayPalette.coral) {
                        showTopUp = true
                    }
                    walletActionTile(icon: "paperplane.fill", title: "Send AED", color: LipslayPalette.navBlue) {
                        vm.error = nil
                        showSendSheet = true
                    }
                    walletActionTile(icon: "gift.fill", title: "Redeem", color: LipslayPalette.luxeGold) {
                        vm.error = nil
                        showRedeemSheet = true
                    }
                    walletActionTile(icon: "bolt.shield.fill", title: "2X Pass", color: LipslayPalette.emerald) {
                        showPowerPass = true
                    }
                }
                .padding(.horizontal, 20)

                // Atelier Watch & Earn + Partner Beauty Showcase / Spin Wheel (Guideline 3.1.1-safe complimentary reward)
                CustomerWatchAndEarnCard()
                    .padding(.horizontal, 20)

                // Ledger Header & Filter Pills
                HStack {
                    Text("Statement & Receipts")
                        .font(.titleMedium)
                        .foregroundColor(LipslayPalette.ink)
                    Spacer()
                    HStack(spacing: 6) {
                        filterChip("All", tag: "all")
                        filterChip("In", tag: "credit")
                        filterChip("Out", tag: "debit")
                    }
                }
                .padding(.horizontal, 20)

                if filteredStatement.isEmpty {
                    LipslayEmptyState(
                        icon: "list.bullet.rectangle",
                        title: "No transactions yet",
                        subtitle: "Top up your wallet or activate a 2X Power Pass to view statement receipts."
                    )
                } else {
                    VStack(spacing: 0) {
                        ForEach(filteredStatement) { entry in
                            Button {
                                selectedReceiptEntry = entry
                            } label: {
                                LedgerRow(entry: entry)
                            }
                            .buttonStyle(.plain)
                            Divider().padding(.leading, 56)
                        }

                        if vm.hasMoreStatement {
                            Button {
                                Task { await vm.loadNextStatementPage() }
                            } label: {
                                HStack(spacing: 8) {
                                    if vm.isLoadingMoreStatement {
                                        ProgressView().scaleEffect(0.85)
                                    } else {
                                        Image(systemName: "arrow.down.circle")
                                    }
                                    Text(vm.isLoadingMoreStatement ? "Loading statement…" : "Load More Activity")
                                        .font(.labelLarge)
                                }
                                .foregroundColor(LipslayPalette.navBlue)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                            }
                            .buttonStyle(.plain)
                            .disabled(vm.isLoadingMoreStatement)
                        }
                    }
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .padding(.horizontal, 20)
                }
            }
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .task {
            await vm.fetchBalance()
            await vm.fetchSavedCards()
            await vm.fetchStatement()
        }
        .refreshable {
            await vm.fetchBalance()
            await vm.fetchSavedCards()
            await vm.fetchStatement()
        }
        .sheet(isPresented: $showTopUp) { TopUpSheet() }
        .sheet(isPresented: $showPowerPass) { RewardsHubView() }
        .sheet(isPresented: $showSendSheet) { sendMoneySheet }
        .sheet(isPresented: $showRedeemSheet) { redeemVoucherSheet }
        .sheet(isPresented: $showAddCardSheet) { WalletSaveNewCardSheet(vm: vm) }
        .sheet(item: $selectedReceiptEntry) { entry in
            WalletTransactionReceiptSheet(entry: entry)
        }
        .navigationBarHidden(true)
    }

    private func filterChip(_ title: String, tag: String) -> some View {
        let active = ledgerFilter == tag
        return Button {
            ledgerFilter = tag
        } label: {
            Text(title)
                .font(.labelSmall)
                .foregroundColor(active ? .white : LipslayPalette.mute)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(active ? LipslayPalette.navBlue : LipslayPalette.surface2)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var balanceCard: some View {
        VStack(spacing: 16) {
            HStack {
                Text("LIPSLAY WALLET")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(LipslayPalette.atelierOnGold)
                    .kerning(1.1)
                Spacer()
                Text("PREPAID VIP")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundColor(LipslayPalette.atelierOnGold)
                    .kerning(0.8)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(LipslayPalette.atelierOnGold.opacity(0.12))
                    .overlay(Capsule().stroke(LipslayPalette.atelierOnGold.opacity(0.32), lineWidth: 1))
                    .clipShape(Capsule())
            }

            HStack(alignment: .bottom, spacing: 6) {
                Text(vm.currency)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(LipslayPalette.atelierOnGold.opacity(0.82))
                    .padding(.bottom, 4)
                Text(String(format: "%.2f", vm.balance))
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundColor(LipslayPalette.atelierOnGold)
            }

            // GIFT WALLET (12.5% PER BOOKING) + PENDING ESCROW breakdown pills
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("🎁 GIFT WALLET")
                        .font(.system(size: 9.5, weight: .heavy))
                        .foregroundColor(LipslayPalette.atelierOnGold.opacity(0.76))
                    Text("\(vm.currency) \(String(format: "%.2f", max(vm.promoBalanceAed, vm.bonusBalance)))")
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(LipslayPalette.atelierOnGold)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(LipslayPalette.atelierOnGold.opacity(0.09))
                .overlay(RoundedRectangle(cornerRadius: Radius.xs).stroke(LipslayPalette.atelierOnGold.opacity(0.16), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: Radius.xs))

                VStack(alignment: .leading, spacing: 2) {
                    Text("PENDING ESCROW")
                        .font(.system(size: 9.5, weight: .heavy))
                        .foregroundColor(LipslayPalette.atelierOnGold.opacity(0.76))
                    Text("\(vm.currency) \(String(format: "%.2f", vm.pendingEscrowBalance))")
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(LipslayPalette.atelierOnGold)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(LipslayPalette.atelierOnGold.opacity(0.09))
                .overlay(RoundedRectangle(cornerRadius: Radius.xs).stroke(LipslayPalette.atelierOnGold.opacity(0.16), lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
            }

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showTopUp = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .bold))
                    Text("Add Funds via Live Stripe")
                        .font(.system(size: 14, weight: .bold))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .foregroundColor(LipslayPalette.luxeGoldChampagne)
                .background(LipslayPalette.atelierOnGold)
                .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(20)
        .background(LipslayGradients.champagneGold)
        .overlay(
            RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .stroke(Color.white.opacity(0.35), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .shadow(color: LipslayPalette.luxeGold.opacity(0.26), radius: 14, y: 6)
        .padding(.horizontal, 20)
    }

    private var loyaltyGemBar: some View {
        let nextMilestone = vm.loyaltyPoints < 250 ? 250 : (vm.loyaltyPoints < 1000 ? 1000 : 2500)
        let progress = min(1.0, Double(vm.loyaltyPoints) / Double(max(1, nextMilestone)))
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "diamond.fill")
                        .foregroundColor(LipslayPalette.coral)
                    Text("Loyalty Gem Bar • \(vm.loyaltyTierLabel)")
                        .font(.labelLarge)
                        .foregroundColor(LipslayPalette.ink)
                }
                Spacer()
                Text("\(vm.loyaltyPoints) Gems (≈ \(vm.currency) \(String(format: "%.2f", vm.loyaltyRedeemableAED)))")
                    .font(.caption.weight(.bold))
                    .foregroundColor(LipslayPalette.emerald)
            }
            ProgressView(value: progress)
                .tint(LipslayPalette.coral)
            Text("Earn Gems on every Home Salon booking, Mall order & Power Pass recharge.")
                .font(.caption2)
                .foregroundColor(LipslayPalette.mute)
        }
        .padding(14)
        .background(LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .padding(.horizontal, 20)
    }

    private var savedCardsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Saved Stripe Cards", systemImage: "creditcard.fill")
                    .font(.titleSmall)
                    .foregroundColor(LipslayPalette.ink)
                Spacer()
                Button {
                    showAddCardSheet = true
                } label: {
                    Label("Add Card", systemImage: "plus.circle.fill")
                        .font(.caption.weight(.bold))
                        .foregroundColor(LipslayPalette.coral)
                }
            }

            if vm.savedCards.isEmpty {
                Text("No saved cards yet. Add a Visa or Mastercard via 3DS SetupIntent for 1-tap checkout.")
                    .font(.caption)
                    .foregroundColor(LipslayPalette.mute)
            } else {
                ForEach(vm.savedCards) { card in
                    HStack(spacing: 10) {
                        Image(systemName: "creditcard.and.123")
                            .foregroundColor(LipslayPalette.navBlue)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(card.displayLabel)
                                .font(.bodySmall.weight(.bold))
                                .foregroundColor(LipslayPalette.ink)
                            if !card.expiryLabel.isEmpty {
                                Text("Expires \(card.expiryLabel)")
                                    .font(.caption2)
                                    .foregroundColor(LipslayPalette.mute)
                            }
                        }
                        Spacer()
                        if card.isDefault {
                            Text("DEFAULT")
                                .font(.system(size: 9, weight: .heavy))
                                .foregroundColor(LipslayPalette.emerald)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(LipslayPalette.emerald.opacity(0.14))
                                .clipShape(Capsule())
                        }
                        Button(role: .destructive) {
                            Task { await vm.removeSavedCard(card) }
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                                .foregroundColor(LipslayPalette.danger)
                        }
                    }
                    .padding(10)
                    .background(LipslayPalette.pageBg)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                }
            }
        }
        .padding(14)
        .background(LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .padding(.horizontal, 20)
    }

    private func walletActionTile(icon: String, title: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundColor(color)
                Text(title)
                    .font(.labelMedium)
                    .foregroundColor(LipslayPalette.ink)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(LipslayPalette.surface2)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var sendMoneySheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Transfer Lipslay Wallet Credit")
                        .font(.headlineSmall)
                        .foregroundColor(LipslayPalette.ink)
                    TextField("Recipient phone or email", text: $recipientInput)
                        .textInputAutocapitalization(.never)
                        .padding(12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                    TextField("Amount in AED", text: $sendAmountInput)
                        .keyboardType(.decimalPad)
                        .padding(12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                    TextField("Gift message (optional)", text: $sendNoteInput)
                        .padding(12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm))

                    if let err = vm.error {
                        Text(err).font(.bodySmall).foregroundColor(LipslayPalette.danger)
                    }

                    LipslayPrimaryButton(title: "Send Instant Credit", icon: "paperplane.fill", busy: vm.isLoading) {
                        let amt = Double(sendAmountInput) ?? 0
                        guard amt > 0 else { return }
                        Task {
                            if await vm.sendMoney(recipient: recipientInput, amount: amt, note: sendNoteInput) {
                                showSendSheet = false
                                recipientInput = ""
                                sendAmountInput = ""
                                sendNoteInput = ""
                            }
                        }
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Send AED")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { showSendSheet = false }
                }
            }
        }
    }

    private var redeemVoucherSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Redeem Gift Card or Voucher")
                        .font(.headlineSmall)
                        .foregroundColor(LipslayPalette.ink)
                    TextField("Enter voucher code (e.g. LIPS-GIFT100)", text: $voucherCodeInput)
                        .textInputAutocapitalization(.characters)
                        .padding(12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm))

                    if let err = vm.error {
                        Text(err).font(.bodySmall).foregroundColor(LipslayPalette.danger)
                    }

                    LipslayPrimaryButton(title: "Redeem Now", icon: "gift.fill", busy: vm.isLoading) {
                        Task {
                            if await vm.redeemCode(voucherCodeInput) {
                                showRedeemSheet = false
                                voucherCodeInput = ""
                            }
                        }
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Redeem Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { showRedeemSheet = false }
                }
            }
        }
    }
}

// MARK: - Save New Card Sheet (`POST /account/setup-intent`)

private struct WalletSaveNewCardSheet: View {
    @ObservedObject var vm: WalletViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var cardState = InlineStripeCardFormState()
    @State private var isSaving = false
    @State private var localError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Save a Card for 1-Tap Checkout")
                        .font(.headlineSmall)
                        .foregroundColor(LipslayPalette.ink)
                    Text("Your card is tokenized directly with Stripe Live 3DS — card numbers never touch Lipslay servers.")
                        .font(.bodySmall)
                        .foregroundColor(LipslayPalette.mute)

                    InlineStripeCardFormView(
                        cardState: $cardState,
                        savedCards: [],
                        showSaveCardToggle: false,
                        onOpenPaymentSheetFallback: {
                            Task { await saveViaPaymentSheet() }
                        }
                    )

                    if let err = localError ?? vm.error {
                        Text(err)
                            .font(.bodySmall)
                            .foregroundColor(LipslayPalette.danger)
                    }

                    LipslayPrimaryButton(
                        title: cardState.isBlank ? "Open Stripe Card Sheet" : "Verify & Save Card",
                        icon: "lock.shield.fill",
                        busy: isSaving
                    ) {
                        Task {
                            if cardState.isBlank {
                                await saveViaPaymentSheet()
                            } else {
                                await saveInlineCard()
                            }
                        }
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Add Card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func saveInlineCard() async {
        localError = nil
        if let err = cardState.validationError {
            localError = err
            return
        }
        guard let exp = cardState.parsedExpiry else { return }
        isSaving = true
        defer { isSaving = false }

        do {
            if let setup = await vm.createSetupIntentForSavingCard(), !setup.clientSecret.isEmpty {
                let pmId = try await StripeService.shared.confirmInlineCardPayment(
                    clientSecret: setup.clientSecret,
                    number: cardState.rawDigits,
                    expMonth: exp.month,
                    expYear: exp.year,
                    cvc: cardState.cvc,
                    cardholderName: cardState.cardholderName,
                    publishableKey: setup.publishableKey
                )
                await vm.attachOrRefreshSavedCard(paymentMethodId: pmId)
            } else {
                let pmId = try await StripeService.shared.createCardPaymentMethod(
                    number: cardState.rawDigits,
                    expMonth: exp.month,
                    expYear: exp.year,
                    cvc: cardState.cvc,
                    cardholderName: cardState.cardholderName,
                    publishableKey: vm.stripePublishableKey
                )
                await vm.attachOrRefreshSavedCard(paymentMethodId: pmId)
            }
            vm.successMessage = "Card saved securely!"
            dismiss()
        } catch {
            localError = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    private func saveViaPaymentSheet() async {
        localError = nil
        isSaving = true
        defer { isSaving = false }

        guard let setup = await vm.createSetupIntentForSavingCard(), !setup.clientSecret.isEmpty else {
            localError = vm.error ?? "Unable to start card setup right now."
            return
        }
        let ok = await StripeService.shared.presentPayment(
            clientSecret: setup.clientSecret,
            publishableKey: setup.publishableKey,
            customerId: setup.customerId,
            ephemeralKey: setup.ephemeralKey
        )
        if ok {
            await vm.attachOrRefreshSavedCard()
            vm.successMessage = "Card saved securely!"
            dismiss()
        } else {
            localError = "Card setup was cancelled."
        }
    }
}

// MARK: - Transaction Receipt Detail Sheet

struct WalletTransactionReceiptSheet: View {
    let entry: WalletLedgerEntry
    @Environment(\.dismiss) private var dismiss

    private var shareSummary: String {
        """
        Lipslay UAE Wallet Receipt
        Transaction ID: \(entry.transactionId)
        Type: \(entry.isCredit ? "Credit (+)" : "Debit (-)")
        Amount: \(entry.currency) \(String(format: "%.2f", entry.amount))
        Reference: \(entry.reference ?? "Wallet Activity")
        Date: \(entry.date)
        Status: \(entry.status.uppercased())
        """
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                ZStack {
                    Circle()
                        .fill((entry.isCredit ? LipslayPalette.emerald : LipslayPalette.coral).opacity(0.14))
                        .frame(width: 72, height: 72)
                    Image(systemName: entry.isCredit ? "arrow.down.left.circle.fill" : "arrow.up.right.circle.fill")
                        .font(.system(size: 36))
                        .foregroundColor(entry.isCredit ? LipslayPalette.emerald : LipslayPalette.coral)
                }
                .padding(.top, 12)

                Text("\(entry.isCredit ? "+" : "-")\(entry.currency) \(String(format: "%.2f", entry.amount))")
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                    .foregroundColor(entry.isCredit ? LipslayPalette.emerald : LipslayPalette.ink)

                StatusPill(status: entry.status)

                VStack(spacing: 12) {
                    detailRow("Transaction ID", entry.transactionId)
                    Divider()
                    detailRow("Reference", entry.reference ?? (entry.isCredit ? "Wallet Top-Up" : "Wallet Payment"))
                    if !entry.descriptionText.isEmpty && entry.descriptionText != entry.reference {
                        detailRow("Details", entry.descriptionText)
                    }
                    detailRow("Direction", entry.isCredit ? "Credit (Money In)" : "Debit (Money Out)")
                    detailRow("Date", entry.date)
                    if entry.runningBalance > 0 {
                        detailRow("Balance After", "\(entry.currency) \(String(format: "%.2f", entry.runningBalance))")
                    }
                }
                .padding(16)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .padding(.horizontal, 20)

                Spacer()

                HStack(spacing: 12) {
                    Button {
                        UIPasteboard.general.string = entry.transactionId
                    } label: {
                        Label("Copy ID", systemImage: "doc.on.doc")
                            .font(.labelLarge)
                            .foregroundColor(LipslayPalette.ink)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(LipslayPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                    }

                    ShareLink(item: shareSummary) {
                        Label("Share Receipt", systemImage: "square.and.arrow.up")
                            .font(.labelLarge)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(LipslayGradients.coralCta)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Transaction Receipt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.caption)
                .foregroundColor(LipslayPalette.mute)
            Spacer()
            Text(value)
                .font(.caption.weight(.semibold))
                .foregroundColor(LipslayPalette.ink)
                .multilineTextAlignment(.trailing)
        }
    }
}

struct LedgerRow: View {
    let entry: WalletLedgerEntry

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: entry.isCredit ? "arrow.down.left" : "arrow.up.right")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(entry.isCredit ? LipslayPalette.emerald : LipslayPalette.danger)
                .frame(width: 28, height: 28)
                .background((entry.isCredit ? LipslayPalette.emerald : LipslayPalette.danger).opacity(0.12))
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.reference ?? (entry.isCredit ? "Top-up" : "Payment"))
                    .font(.bodyMedium).foregroundColor(LipslayPalette.ink).lineLimit(1)
                Text(entry.date).font(.labelSmall).foregroundColor(LipslayPalette.subtle)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(entry.isCredit ? "+" : "-")\(entry.currency) \(Money.format(entry.amount))")
                    .font(.titleSmall)
                    .foregroundColor(entry.isCredit ? LipslayPalette.emerald : LipslayPalette.ink)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(LipslayPalette.subtle)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
