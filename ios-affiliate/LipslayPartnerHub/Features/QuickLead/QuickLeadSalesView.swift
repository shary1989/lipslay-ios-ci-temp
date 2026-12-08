import SwiftUI
import UIKit

/// ⚡ 10-Second Quick Lead Sales (`50%` Half-Commission Assisted Closing + Smart WhatsApp Paste + Live Lead Status).
/// Works seamlessly both inside `PartnerStudioTabView` (`isSheetModal == false`) and as a fast modal sheet (`isSheetModal == true`).
struct QuickLeadSalesView: View {
    var isSheetModal: Bool = false

    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var customerName: String = ""
    @State private var customerPhone: String = ""
    @State private var selectedCategory: QuickLeadServiceCategory = .salon
    @State private var selectedCity: String = "Dubai"
    @State private var selectedOfferRef: String = ""
    @State private var inquiryNotes: String = ""
    @State private var consentConfirmed: Bool = true
    @State private var rawPastedClipboard: String = ""
    @State private var showExplainerDetails: Bool = false
    @State private var showLocalSmartContactsSheet: Bool = false

    private var summary: QuickLeadSummary {
        viewModel.quickLeadSummary
    }

    var body: some View {
        Group {
            if isSheetModal {
                NavigationStack {
                    mainScrollContent
                        .navigationTitle("⚡ 10-Second Quick Lead")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("Done") {
                                    dismiss()
                                }
                                .font(.subheadline.weight(.semibold))
                            }
                            ToolbarItem(placement: .topBarTrailing) {
                                Button {
                                    viewModel.openContextualHelp(context: "quick_lead")
                                } label: {
                                    Image(systemName: "questionmark.circle")
                                        .foregroundStyle(PartnerHubTheme.royalBlue)
                                }
                                .accessibilityLabel("Quick Lead Help")
                            }
                        }
                }
            } else {
                mainScrollContent
            }
        }
        .onAppear {
            if !viewModel.preselectedQuickLeadOfferRef.isEmpty {
                selectedOfferRef = viewModel.preselectedQuickLeadOfferRef
                if let matched = viewModel.offers.first(where: { $0.offerRef == viewModel.preselectedQuickLeadOfferRef }) {
                    selectedCategory = QuickLeadServiceCategory.from(matched.category)
                    if SmartQuickLeadClipboardParser.supportedCities.contains(matched.city) {
                        selectedCity = matched.city
                    }
                }
            }
            if let prefilled = viewModel.prefilledQuickLeadContact {
                customerName = prefilled.name
                customerPhone = prefilled.phone
                selectedCity = prefilled.city
                viewModel.prefilledQuickLeadContact = nil
            }
        }
        .onChange(of: viewModel.prefilledQuickLeadContact) { _, prefilled in
            guard let prefilled else { return }
            customerName = prefilled.name
            customerPhone = prefilled.phone
            selectedCity = prefilled.city
            viewModel.prefilledQuickLeadContact = nil
        }
        .sheet(isPresented: $showLocalSmartContactsSheet) {
            AffiliateSmartContactsSheet(initialTab: 1)
                .environmentObject(viewModel)
        }
        .task {
            await viewModel.loadQuickLeads()
        }
    }

    private var mainScrollContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                quickLeadHeroCard

                summaryMetricsGrid

                halfCommissionExplainerCard

                tenSecondSubmissionFormCard

                livePizzaTrackerSection
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(PartnerHubTheme.pageBackground.ignoresSafeArea())
        .refreshable {
            await viewModel.loadQuickLeads()
        }
    }

    // MARK: - 1. Hero Header Card

    private var quickLeadHeroCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.heart.fill")
                        .foregroundStyle(PartnerHubTheme.gold)
                    Text("ASSISTED CLOSING • 50% COMMISSION")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(PartnerHubTheme.gold)
                }
                Spacer()
                Text("\(Int(summary.halfCommissionSharePct.rounded()))% Split")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.16))
                    .clipShape(Capsule())
            }

            Text("10-Second Warm Lead Drop")
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)

            Text("Someone asked you on WhatsApp or DM for home salon, spa, nails, Abu Dhabi cleaning, or Hamsafar? Paste their message in 1 tap — Lipslay's Reception Closer calls, books the slot, and credits 50% Commission to your wallet!")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.88))
        }
        .padding(18)
        .background(PartnerHubTheme.heroGradient)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - 2. Summary Metrics Grid

    private var summaryMetricsGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            PartnerStatTile(
                label: "Pending (48h)",
                value: viewModel.formattedWalletAmount(summary.escrowHalfCpaAed),
                subtitle: "48h booking safety",
                icon: "clock.badge.checkmark.fill",
                accent: PartnerHubTheme.amber
            )

            PartnerStatTile(
                label: "Cleared Commission",
                value: viewModel.formattedWalletAmount(summary.earnedHalfCpaAed),
                subtitle: "Ready for IBAN settlement",
                icon: "banknote.fill",
                accent: PartnerHubTheme.emerald
            )

            PartnerStatTile(
                label: "Submitted Leads",
                value: AEDFormatter.compactCount(max(summary.totalLeads, viewModel.quickLeads.count)),
                subtitle: "Warm inquiries",
                icon: "paperplane.fill",
                accent: PartnerHubTheme.royalBlue
            )

            PartnerStatTile(
                label: "Confirmed Bookings",
                value: AEDFormatter.compactCount(summary.bookedCount),
                subtitle: "Closed by concierge",
                icon: "calendar.badge.checkmark",
                accent: PartnerHubTheme.navy
            )
        }
    }

    // MARK: - 3. Transparent 50% Half-Commission Split Explainer

    private var halfCommissionExplainerCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        showExplainerDetails.toggle()
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "person.2.wave.2.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(PartnerHubTheme.royalBlue)
                            .frame(width: 32, height: 32)
                            .background(PartnerHubTheme.royalBlue.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                        VStack(alignment: .leading, spacing: 2) {
                            Text("How the 50% / 50% Assisted Split Works")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.primary)
                            Text("You drop the warm lead (50%) • Reception closes the booking (50%)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Image(systemName: showExplainerDetails ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)

                if showExplainerDetails {
                    Divider()
                    VStack(alignment: .leading, spacing: 7) {
                        explainerBullet(
                            icon: "link.circle.fill",
                            tint: PartnerHubTheme.royalBlue,
                            text: "Self-Checkout Link = 100% Full Commission: When a client taps your ShareLink or Bio-Shop URL and books on their own, you keep 100% of the creator commission."
                        )
                        explainerBullet(
                            icon: "phone.arrow.up.right.circle.fill",
                            tint: PartnerHubTheme.emerald,
                            text: "10-Second Quick Lead = 50% Commission: When a busy client prefers a human phone/WhatsApp call, Lipslay's multilingual Reception Coordinator handles slot matching, pricing questions, and dispatch while you earn 50% hands-free!"
                        )
                        explainerBullet(
                            icon: "lock.shield.fill",
                            tint: PartnerHubTheme.amber,
                            text: "Live Lead Status: Track every stage (`Submitted -> Contacted -> Booked -> Completed -> 50% Paid`) right below with privacy-masked phone protection."
                        )
                    }
                }
            }
        }
    }

    private func explainerBullet(icon: String, tint: Color, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.top, 1)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 4. 10-Second Quick Lead Form + Smart WhatsApp Paste

    private var tenSecondSubmissionFormCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Drop a Warm Lead in 10 Seconds", systemImage: "bolt.fill")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Spacer()
                    PartnerBadgePill(title: "Zero Spam", icon: "checkmark.shield.fill", tint: PartnerHubTheme.emerald)
                }

                // Smart Clipboard Paste Row
                Button {
                    handleSmartPasteFromClipboard()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.on.clipboard.fill")
                            .font(.system(size: 13, weight: .bold))
                        Text("📋 Smart Paste from WhatsApp")
                            .font(.footnote.weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .background(PartnerHubTheme.royalBlue)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)

                // 1-Tap Contacts & 50% CPA Eligibility Hub Button
                Button {
                    PartnerHaptics.lightImpact()
                    if isSheetModal {
                        showLocalSmartContactsSheet = true
                    } else {
                        viewModel.openSmartContactsModal(initialTab: 1)
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "person.crop.rectangle.stack.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(PartnerHubTheme.champagneLight)
                        Text("📒 Contacts")
                            .font(.footnote.weight(.heavy))
                            .foregroundStyle(.white)
                        Spacer()
                        Text(
                            viewModel.smartContactsState.totalSynced > 0
                                ? "\(viewModel.smartContactsState.inviteContacts.count) Eligible 50% CPA"
                                : "Check 50% CPA"
                        )
                        .font(.system(size: 10.5, weight: .heavy))
                        .foregroundStyle(PartnerHubTheme.emerald)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.12))
                        .clipShape(Capsule())
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 42)
                    .background(PartnerHubTheme.obsidian)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(PartnerHubTheme.champagneGold.opacity(0.55), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)

                // Customer Name & Phone
                VStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Customer Name")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("e.g. Sara Al Mansoori", text: $customerName)
                            .textContentType(.name)
                            .padding(.horizontal, 12)
                            .frame(height: 44)
                            .background(PartnerHubTheme.inputBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Customer WhatsApp / Mobile Number")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("05X XXX XXXX", text: $customerPhone)
                            .keyboardType(.phonePad)
                            .textContentType(.telephoneNumber)
                            .padding(.horizontal, 12)
                            .frame(height: 44)
                            .background(PartnerHubTheme.inputBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }

                // 7 Service Category Chips
                VStack(alignment: .leading, spacing: 6) {
                    Text("Service Needed")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(QuickLeadServiceCategory.allCases) { cat in
                                let active = (selectedCategory == cat)
                                Button {
                                    PartnerHaptics.lightImpact()
                                    selectedCategory = cat
                                    if let preferredCity = cat.preferredDefaultCity {
                                        selectedCity = preferredCity
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: cat.systemImage)
                                            .font(.system(size: 11, weight: .semibold))
                                        Text(cat.label)
                                            .font(.system(size: 12, weight: .semibold))
                                    }
                                    .foregroundStyle(active ? .white : PartnerHubTheme.textPrimary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(active ? PartnerHubTheme.navy : PartnerHubTheme.inputBackground)
                                    .clipShape(Capsule())
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(active ? PartnerHubTheme.champagneGold.opacity(0.85) : PartnerHubTheme.cardBorder, lineWidth: active ? 1.2 : 0.8)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                // 6 City Chips
                VStack(alignment: .leading, spacing: 6) {
                    Text("Customer City / Zone")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(SmartQuickLeadClipboardParser.supportedCities, id: \.self) { city in
                                let active = (selectedCity == city)
                                Button {
                                    PartnerHaptics.lightImpact()
                                    selectedCity = city
                                } label: {
                                    Text(city)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(active ? .white : PartnerHubTheme.textPrimary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(active ? PartnerHubTheme.royalBlue : PartnerHubTheme.inputBackground)
                                        .clipShape(Capsule())
                                        .overlay(
                                            Capsule()
                                                .strokeBorder(active ? PartnerHubTheme.champagneGold.opacity(0.75) : PartnerHubTheme.cardBorder, lineWidth: active ? 1.2 : 0.8)
                                        )
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                // Optional Specific Specialist / Offer Picker
                if !viewModel.offers.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Preferred Specialist or Offer (Optional)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        Picker("Preferred Offer", selection: $selectedOfferRef) {
                            Text("✨ Auto-Match Best Available Specialist").tag("")
                            ForEach(viewModel.offers.prefix(25)) { offer in
                                Text("\(offer.title) (\(offer.city))").tag(offer.offerRef)
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .frame(height: 42)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }

                // Short Notes
                VStack(alignment: .leading, spacing: 4) {
                    Text("Preferred Time / Service Notes (Optional)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("e.g. Friday 5 PM blowdry & manicure at Dubai Marina", text: $inquiryNotes)
                        .padding(.horizontal, 12)
                        .frame(height: 44)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                // Consent Toggle
                Toggle(isOn: $consentConfirmed) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Customer Consent Confirmed")
                            .font(.caption.weight(.bold))
                        Text("This person asked for a Lipslay home booking, quote, or callback (no cold/scraped numbers).")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(PartnerHubTheme.emerald)

                // Submit CTA
                Button {
                    Task {
                        let ok = await viewModel.submitQuickLead(
                            customerName: customerName,
                            phone: customerPhone,
                            city: selectedCity,
                            category: selectedCategory,
                            offerRef: selectedOfferRef.isEmpty ? nil : selectedOfferRef,
                            notes: inquiryNotes,
                            consentConfirmed: consentConfirmed,
                            rawPastedText: rawPastedClipboard.isEmpty ? nil : rawPastedClipboard
                        )
                        if ok {
                            customerName = ""
                            customerPhone = ""
                            inquiryNotes = ""
                            rawPastedClipboard = ""
                            if isSheetModal {
                                dismiss()
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if viewModel.isSubmittingQuickLead {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: "bolt.heart.fill")
                        }
                        Text(viewModel.isSubmittingQuickLead ? "Routing to Reception Closer…" : "⚡ Submit 10-Second Lead (Earn 50% Commission)")
                            .font(.subheadline.weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(consentConfirmed ? PartnerHubTheme.emerald : Color.gray)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .disabled(viewModel.isSubmittingQuickLead)
            }
        }
    }

    // MARK: - 5. Live Lead Status Section

    private var livePizzaTrackerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Live Lead Status", systemImage: "chart.bar.doc.horizontal.fill")
                    .font(.headline)
                Spacer()
                if viewModel.isLoadingQuickLeads {
                    ProgressView()
                        .scaleEffect(0.8)
                } else {
                    Text("\(viewModel.quickLeads.count) Tracked")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }

            if viewModel.quickLeads.isEmpty {
                PartnerSectionCard {
                    VStack(spacing: 10) {
                        Image(systemName: "sparkles.tv")
                            .font(.system(size: 30))
                            .foregroundStyle(PartnerHubTheme.royalBlue)
                        Text("No Quick Leads Submitted Yet")
                            .font(.subheadline.weight(.bold))
                        Text("Whenever a friend, follower, or Live viewer drops their number asking for a service, paste it above. Watch every lead progress from Submitted -> Contacted -> Booked -> Completed -> 50% Paid right here!")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(viewModel.quickLeads) { item in
                        QuickLeadPizzaTrackerCard(
                            lead: item,
                            formattedEstAmount: viewModel.formattedWalletAmount(
                                item.earnedHalfCpaAed > 0 ? item.earnedHalfCpaAed : item.estimatedHalfCpaAed
                            )
                        )
                    }
                }
            }
        }
    }

    // MARK: - Smart Clipboard Helpers

    private func handleSmartPasteFromClipboard() {
        guard let raw = UIPasteboard.general.string,
              !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            viewModel.showBanner("Clipboard is empty — copy a WhatsApp message first to smart-fill!", isError: true)
            return
        }
        applyParsedClipboardText(raw)
    }

    private func applyParsedClipboardText(_ raw: String) {
        rawPastedClipboard = raw
        let parsed = SmartQuickLeadClipboardParser.parse(raw)
        if !parsed.customerName.isEmpty {
            customerName = parsed.customerName
        }
        if !parsed.phone.isEmpty {
            customerPhone = parsed.phone
        }
        if let cat = parsed.category {
            selectedCategory = cat
        }
        if let city = parsed.city {
            selectedCity = city
        } else if let prefCity = selectedCategory.preferredDefaultCity {
            selectedCity = prefCity
        }
        if !parsed.notes.isEmpty {
            inquiryNotes = parsed.notes
        }
        viewModel.showBanner("Smart-filled lead details from message! Review & submit in 1 tap.")
    }
}

// MARK: - 5-Stage Live Lead Status Row Card (`Submitted -> Contacted -> Booked -> Completed -> 50% Paid`)

private struct QuickLeadPizzaTrackerCard: View {
    let lead: QuickLeadItem
    let formattedEstAmount: String

    private var isPaidStage: Bool {
        lead.stageIndex >= 5
    }

    var body: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(lead.customerName)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.primary)
                            PartnerBadgePill(
                                title: lead.categoryEnum.label,
                                icon: lead.categoryEnum.systemImage,
                                tint: PartnerHubTheme.royalBlue
                            )
                        }
                        HStack(spacing: 8) {
                            Label(lead.maskedPhone, systemImage: "lock.fill")
                            Text("•")
                            Label(lead.city, systemImage: "mappin.and.ellipse")
                            Text("•")
                            Text(lead.submittedAt)
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(formattedEstAmount)
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                            .foregroundStyle(isPaidStage ? PartnerHubTheme.emerald : PartnerHubTheme.textPrimary)
                        Text(isPaidStage ? "50% Credited" : "Est. 50% Commission")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(isPaidStage ? PartnerHubTheme.emerald : PartnerHubTheme.amber)
                    }
                }

                // 5-Node Horizontal Lead Progress Tracker
                HStack(spacing: 0) {
                    ForEach(QuickLeadPizzaStage.allCases) { stage in
                        let reached = lead.stageIndex >= stage.rawValue
                        let current = lead.stageIndex == stage.rawValue

                        VStack(spacing: 5) {
                            ZStack {
                                Circle()
                                    .fill(reached ? (stage == .halfPaid ? PartnerHubTheme.emerald : PartnerHubTheme.royalBlue) : PartnerHubTheme.inputBackground)
                                    .frame(width: current ? 26 : 22, height: current ? 26 : 22)

                                Image(systemName: stage.systemImage)
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(reached ? .white : .secondary)
                            }

                            Text(stage.shortLabel)
                                .font(.system(size: 9, weight: current ? .bold : .medium))
                                .foregroundStyle(reached ? .primary : .secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)

                        if stage.rawValue < QuickLeadPizzaStage.allCases.count {
                            Rectangle()
                                .fill(lead.stageIndex > stage.rawValue ? PartnerHubTheme.royalBlue : PartnerHubTheme.subtleBorder)
                                .frame(height: 2)
                                .padding(.bottom, 14)
                        }
                    }
                }
                .padding(.vertical, 4)

                HStack(spacing: 6) {
                    Image(systemName: "headphones.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(PartnerHubTheme.emerald)
                    Text(lead.closerStatusLabel)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(PartnerHubTheme.inputBackground)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
        }
    }
}
