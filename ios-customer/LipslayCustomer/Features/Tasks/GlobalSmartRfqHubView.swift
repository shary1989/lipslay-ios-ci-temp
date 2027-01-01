import SwiftUI

/// Android `v1.5.29` Parity: Global Smart RFQ & Quote Requests Hub (`GlobalSmartRfqHubSheet.kt` + `RfqDirectoryScreens.kt`).
/// Supports:
///  - `GET /v1/rfq/schemas` (dynamic UAE & Global service industries)
///  - `POST /v1/rfq/estimate` (instant AED price range estimate)
///  - `POST /v1/rfq/submit` (submit multi-service / bridal / group / home quote request)
///  - `GET /v1/rfq/my-rfqs` (track submitted RFQs and received specialist quotes)
struct GlobalSmartRfqHubView: View {
    struct RfqIndustryItem: Identifiable, Equatable {
        let key: String
        let title: String
        let icon: String
        var id: String { key }
    }

    struct SubmittedRfqItem: Identifiable {
        let id: String
        let code: String
        let title: String
        let city: String
        let status: String
        let budgetText: String
        let createdAt: String
    }

    @ObservedObject private var session = SessionStore.shared
    private let api = AppEnvironment.shared.api

    @State private var selectedTab: Int = 0 // 0 = New RFQ, 1 = My RFQs
    @State private var industries: [RfqIndustryItem] = [
        RfqIndustryItem(key: "beauty_bridal", title: "Bridal & Event Glam", icon: "sparkles"),
        RfqIndustryItem(key: "home_salon_group", title: "Group Home Salon", icon: "person.3.fill"),
        RfqIndustryItem(key: "home_spa", title: "Home Spa & Wellness", icon: "leaf.fill"),
        RfqIndustryItem(key: "mens_grooming", title: "Gents Grooming", icon: "scissors"),
        RfqIndustryItem(key: "b2b_salon_supply", title: "Salon B2B / Custom", icon: "briefcase.fill")
    ]
    @State private var selectedIndustry: String = "beauty_bridal"
    @State private var titleInput: String = ""
    @State private var detailsInput: String = ""
    @State private var cityInput: String = SessionStore.shared.selectedCityDisplayName
    @State private var areaInput: String = ""
    @State private var budgetInput: String = ""
    @State private var phoneInput: String = SessionStore.shared.phone
    @State private var estimateMessage: String? = nil
    @State private var submitStatus: String? = nil
    @State private var isEstimating = false
    @State private var isSubmitting = false

    @State private var myRfqs: [SubmittedRfqItem] = []
    @State private var isLoadingMyRfqs = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("Mode", selection: $selectedTab) {
                Text("Request Quote").tag(0)
                Text("My Quotes (\(myRfqs.count))").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            if selectedTab == 0 {
                newRfqForm
            } else {
                myRfqsList
            }
        }
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .navigationTitle("Smart Quote Requests (RFQ)")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadSchemas()
            if session.isLoggedIn {
                await loadMyRfqs()
            }
        }
    }

    private var newRfqForm: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Get Instant Custom Quotes")
                        .font(.titleMedium)
                        .foregroundColor(LipslayPalette.ink)
                    Text("Post bridal, group salon, corporate wellness, or custom home service requests and receive verified offers.")
                        .font(.bodySmall)
                        .foregroundColor(LipslayPalette.mute)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(industries) { item in
                            let active = selectedIndustry == item.key
                            Button {
                                selectedIndustry = item.key
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: item.icon)
                                        .font(.caption)
                                    Text(item.title)
                                        .font(.caption.weight(.bold))
                                }
                                .foregroundColor(active ? .white : LipslayPalette.ink)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background(active ? LipslayPalette.coral : LipslayPalette.surface2)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                rfqField("Request Title", placeholder: "e.g. Bridal Makeup + Hair for 3 Ladies", text: $titleInput)
                rfqField("Details & Preferred Date", placeholder: "Describe services, headcount, date & timing", text: $detailsInput, multiline: true)
                HStack(spacing: 10) {
                    rfqField("City", placeholder: "Dubai", text: $cityInput)
                    rfqField("Area", placeholder: "Dubai Marina", text: $areaInput)
                }
                HStack(spacing: 10) {
                    rfqField("Target Budget (AED)", placeholder: "e.g. 600", text: $budgetInput)
                        .keyboardType(.decimalPad)
                    rfqField("Mobile (+971)", placeholder: "+971 50 XXX XXXX", text: $phoneInput)
                        .keyboardType(.phonePad)
                }

                if let est = estimateMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles")
                            .foregroundColor(LipslayPalette.emerald)
                        Text(est)
                            .font(.bodySmall)
                            .foregroundColor(LipslayPalette.ink)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LipslayPalette.emerald.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                }

                if let status = submitStatus {
                    Text(status)
                        .font(.bodySmall.weight(.semibold))
                        .foregroundColor(status.hasPrefix("✅") ? LipslayPalette.emerald : LipslayPalette.danger)
                }

                HStack(spacing: 10) {
                    Button {
                        Task { await fetchEstimate() }
                    } label: {
                        HStack {
                            if isEstimating { ProgressView().scaleEffect(0.8) }
                            Text("AI Estimate")
                                .font(.labelLarge)
                        }
                        .foregroundColor(LipslayPalette.ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isEstimating || isSubmitting)

                    LipslayPrimaryButton(
                        title: "Submit Quote Request",
                        icon: "paperplane.fill",
                        enabled: !isSubmitting,
                        busy: isSubmitting
                    ) {
                        Task { await submitRfq() }
                    }
                }
            }
            .padding(20)
        }
    }

    private var myRfqsList: some View {
        ScrollView {
            VStack(spacing: 12) {
                if isLoadingMyRfqs {
                    ProgressView("Loading your quote requests…")
                        .padding(.top, 40)
                } else if myRfqs.isEmpty {
                    LipslayEmptyState(
                        icon: "doc.text.magnifyingglass",
                        title: "No Quote Requests Yet",
                        subtitle: "Submit a custom request in the first tab to receive verified quotes from UAE specialists."
                    )
                    .padding(.top, 24)
                } else {
                    ForEach(myRfqs) { rfq in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(rfq.title)
                                    .font(.titleSmall)
                                    .foregroundColor(LipslayPalette.ink)
                                Spacer()
                                Text(rfq.status.uppercased())
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(LipslayPalette.coral)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(LipslayPalette.coral.opacity(0.12))
                                    .clipShape(Capsule())
                            }
                            Text("\(rfq.code) · \(rfq.city) · \(rfq.budgetText)")
                                .font(.caption)
                                .foregroundColor(LipslayPalette.mute)
                        }
                        .padding(14)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    }
                }
            }
            .padding(20)
        }
        .refreshable {
            await loadMyRfqs()
        }
    }

    private func rfqField(_ label: String, placeholder: String, text: Binding<String>, multiline: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.caption.weight(.bold))
                .foregroundColor(LipslayPalette.mute)
            if multiline {
                TextField(placeholder, text: text, axis: .vertical)
                    .lineLimit(3...5)
                    .padding(12)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            } else {
                TextField(placeholder, text: text)
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            }
        }
    }

    @MainActor
    private func loadSchemas() async {
        guard let res = try? await api.get("/v1/rfq/schemas") else { return }
        let arr = !res.jsonArray("schemas").isEmpty ? res.jsonArray("schemas") : res.jsonArray("data")
        guard !arr.isEmpty else { return }
        let parsed = arr.compactMap { row -> RfqIndustryItem? in
            let k = row.string("key", default: row.string("industry"))
            let t = row.string("title", default: row.string("name"))
            guard !k.isEmpty, !t.isEmpty else { return nil }
            return RfqIndustryItem(key: k, title: t, icon: "sparkles")
        }
        if !parsed.isEmpty {
            industries = parsed
            if !parsed.contains(where: { $0.key == selectedIndustry }) {
                selectedIndustry = parsed[0].key
            }
        }
    }

    @MainActor
    private func fetchEstimate() async {
        isEstimating = true
        defer { isEstimating = false }
        let payload: [String: Any] = [
            "industry": selectedIndustry,
            "title": titleInput.isEmpty ? selectedIndustry : titleInput,
            "description": detailsInput,
            "city": cityInput,
            "area": areaInput
        ]
        if let res = try? await api.post("/v1/rfq/estimate", payload) {
            let d = res.json("data").object != nil ? res.json("data") : res
            let msg = d.string("summary", default: d.string("message"))
            let low = d.double("min_aed", default: d.double("estimate_min", default: 0))
            let high = d.double("max_aed", default: d.double("estimate_max", default: 0))
            if !msg.isEmpty {
                estimateMessage = msg
            } else if high > 0 {
                estimateMessage = "Estimated UAE Range: AED \(Money.format(low)) – AED \(Money.format(high))"
            } else {
                estimateMessage = "Verified specialists typically respond within 15 minutes."
            }
        } else {
            estimateMessage = "Verified UAE specialists typically respond within 15 minutes with tailored pricing."
        }
    }

    @MainActor
    private func submitRfq() async {
        let cleanTitle = titleInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else {
            submitStatus = "Please enter a request title."
            return
        }
        guard let cleanPhone = LipslayBookingStaffDirectory.normalizedBookingPhone(phoneInput) else {
            submitStatus = "Please enter a valid mobile number (e.g. +971 50 XXX XXXX)."
            return
        }
        isSubmitting = true
        submitStatus = nil
        defer { isSubmitting = false }

        let payload: [String: Any] = [
            "industry": selectedIndustry,
            "title": cleanTitle,
            "description": detailsInput.trimmingCharacters(in: .whitespacesAndNewlines),
            "city": cityInput.isEmpty ? "Dubai" : cityInput,
            "area": areaInput.isEmpty ? cityInput : areaInput,
            "budget_aed": Double(budgetInput) ?? 0,
            "phone": cleanPhone,
            "source": "ios_customer_rfq"
        ]

        do {
            let res = try await api.post("/v1/rfq/submit", payload)
            let code = res.string("rfq_code", default: res.json("data").string("rfq_code", default: "RFQ"))
            submitStatus = "✅ Quote Request \(code) submitted! Specialists will respond shortly."
            titleInput = ""
            detailsInput = ""
            await loadMyRfqs()
            selectedTab = 1
        } catch {
            submitStatus = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    @MainActor
    private func loadMyRfqs() async {
        guard session.isLoggedIn else { return }
        isLoadingMyRfqs = true
        defer { isLoadingMyRfqs = false }
        guard let res = try? await api.get("/v1/rfq/my-rfqs") else { return }
        let arr = !res.jsonArray("rfqs").isEmpty ? res.jsonArray("rfqs") : res.jsonArray("data")
        myRfqs = arr.enumerated().map { idx, row in
            let code = row.string("rfq_code", default: row.string("code", default: "RFQ-\(idx + 1)"))
            let budget = row.double("budget_aed", default: 0)
            return SubmittedRfqItem(
                id: "\(row.int("id", default: idx))_\(code)",
                code: code,
                title: row.string("title", default: "Custom Service Quote"),
                city: row.string("city", default: "Dubai"),
                status: row.string("status", default: "open"),
                budgetText: budget > 0 ? "AED \(Money.format(budget))" : "Open Budget",
                createdAt: row.string("created_at")
            )
        }
    }
}
