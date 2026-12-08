import SwiftUI

/// Dedicated Customer Complaints & Order Support Resolution Screen (`GET /account/complaints` + `POST /user/report`).
/// Strictly LOCK-19 compliant: empty-state safe with zero fabricated/dummy complaints.
struct CustomerComplaintsView: View {
    @ObservedObject private var session = SessionStore.shared
    @State private var complaints: [LipslayJSON] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var statusBanner: String?
    @State private var showNewComplaintSheet = false

    private let api = AppEnvironment.shared.api

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Complaints & Resolution Desk")
                            .font(.titleMedium)
                            .foregroundStyle(LipslayPalette.ink)
                        Text("Track order or service issues directly with Lipslay Support")
                            .font(.caption)
                            .foregroundStyle(LipslayPalette.mute)
                    }
                    Spacer()
                    Button {
                        if session.isLoggedIn {
                            showNewComplaintSheet = true
                        } else {
                            DeepLinks.loginGate.stash(true)
                        }
                    } label: {
                        Label("Report Issue", systemImage: "plus.circle.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(LipslayPalette.coral)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 20)
                .padding(.top, 10)

                if let msg = statusBanner {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(LipslayPalette.emerald)
                        Text(msg)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LipslayPalette.ink)
                        Spacer()
                        Button { statusBanner = nil } label: {
                            Image(systemName: "xmark")
                                .font(.caption2)
                                .foregroundStyle(LipslayPalette.mute)
                        }
                    }
                    .padding(12)
                    .background(LipslayPalette.emerald.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                    .padding(.horizontal, 20)
                }

                if let err = errorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(LipslayPalette.danger)
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(LipslayPalette.danger)
                        Spacer()
                    }
                    .padding(12)
                    .background(LipslayPalette.danger.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                    .padding(.horizontal, 20)
                }

                if !session.isLoggedIn {
                    LipslayEmptyState(
                        icon: "person.badge.key.fill",
                        title: "Sign in to view complaints",
                        subtitle: "Log in to view your filed complaints or submit a new support ticket."
                    )
                    .padding(.top, 24)
                } else if isLoading && complaints.isEmpty {
                    ProgressView()
                        .padding(.top, 40)
                } else if complaints.isEmpty {
                    LipslayEmptyState(
                        icon: "checkmark.shield.fill",
                        title: "No Complaints Filed",
                        subtitle: "You have no open or past complaints. Tap \"Report Issue / New Complaint\" below if you need assistance."
                    )
                    .padding(.top, 24)

                    LipslayPrimaryButton(
                        title: "Report Issue / New Complaint",
                        icon: "exclamationmark.bubble.fill"
                    ) {
                        showNewComplaintSheet = true
                    }
                    .padding(.horizontal, 20)
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(Array(complaints.enumerated()), id: \.offset) { _, c in
                            complaintCard(c)
                        }
                    }
                    .padding(.horizontal, 20)

                    LipslayPrimaryButton(
                        title: "Report Issue / New Complaint",
                        icon: "plus.circle.fill"
                    ) {
                        showNewComplaintSheet = true
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 6)
                }
            }
            .padding(.bottom, 28)
        }
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .navigationTitle("Complaints & Support")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await loadComplaints() }
        .task { await loadComplaints() }
        .sheet(isPresented: $showNewComplaintSheet) {
            CustomerNewComplaintSheet { confirmation in
                statusBanner = confirmation
                Task { await loadComplaints() }
            }
        }
    }

    private func complaintCard(_ item: LipslayJSON) -> some View {
        let ticketId = item.string("ticket_number", default: item.string("reference", default: "#\(item.int("id"))"))
        let subject = item.string("subject", default: item.string("reason", default: item.string("title", default: "Order / Service Complaint")))
        let bodyText = item.string("description", default: item.string("message", default: item.string("details")))
        let status = item.string("status", default: "open")
        let createdAt = item.string("created_at_human", default: item.string("created_at"))
        let resolution = item.string("resolution_note", default: item.string("admin_reply"))

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(ticketId.isEmpty || ticketId == "#0" ? "Support Ticket" : ticketId)
                    .font(.system(size: 11, weight: .heavy, design: .monospaced))
                    .foregroundColor(LipslayPalette.coral)
                Spacer()
                StatusPill(status: status)
            }
            Text(subject)
                .font(.titleSmall)
                .foregroundColor(LipslayPalette.ink)
            if !bodyText.isEmpty {
                Text(bodyText)
                    .font(.bodySmall)
                    .foregroundColor(LipslayPalette.mute)
            }
            if !resolution.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundColor(LipslayPalette.emerald)
                    Text("Resolution: \(resolution)")
                        .font(.caption)
                        .foregroundColor(LipslayPalette.ink)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LipslayPalette.emerald.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            if !createdAt.isEmpty {
                Text(createdAt)
                    .font(.caption2)
                    .foregroundColor(LipslayPalette.subtle)
            }
        }
        .padding(14)
        .background(LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .stroke(LipslayPalette.border, lineWidth: 0.8)
        )
    }

    @MainActor
    private func loadComplaints() async {
        guard session.isLoggedIn else {
            complaints = []
            return
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let res = try await api.get("/account/complaints")
            let root = res.json("data").object != nil ? res.json("data") : res
            let rows = !res.jsonArray("complaints").isEmpty
                ? res.jsonArray("complaints")
                : (!root.jsonArray("complaints").isEmpty
                    ? root.jsonArray("complaints")
                    : (!res.jsonArray("data").isEmpty ? res.jsonArray("data") : root.jsonArray("items")))
            complaints = rows
        } catch {
            complaints = []
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }
}

struct CustomerNewComplaintSheet: View {
    let onSubmitted: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var category = "Booking Quality"
    @State private var orderReference = ""
    @State private var subject = ""
    @State private var details = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    private let api = AppEnvironment.shared.api
    private let categories = [
        "Booking Quality",
        "Late Arrival",
        "Billing / Refund",
        "Mall Order Issue",
        "Safety / Conduct",
        "Other"
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Issue Category")
                        .font(.titleSmall)
                        .foregroundStyle(LipslayPalette.ink)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(categories, id: \.self) { cat in
                                let selected = category == cat
                                Button {
                                    category = cat
                                } label: {
                                    Text(cat)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(selected ? .white : LipslayPalette.ink)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(selected ? LipslayPalette.coral : LipslayPalette.surface2)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    TextField("Booking / Order ID (optional)", text: $orderReference)
                        .keyboardType(.numberPad)
                        .padding(12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm))

                    TextField("Subject (e.g. Delayed specialist arrival)", text: $subject)
                        .padding(12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm))

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Describe what happened")
                            .font(.labelLarge)
                            .foregroundStyle(LipslayPalette.ink)
                        TextEditor(text: $details)
                            .frame(minHeight: 110)
                            .padding(8)
                            .background(LipslayPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                    }

                    if let err = errorMessage {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(LipslayPalette.danger)
                    }

                    LipslayPrimaryButton(
                        title: "Submit Complaint",
                        icon: "paperplane.fill",
                        enabled: !subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            && !details.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            && !isSubmitting,
                        busy: isSubmitting
                    ) {
                        Task { await submit() }
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Report Issue / Complaint")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }

    @MainActor
    private func submit() async {
        let cleanSubject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDetails = details.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSubject.isEmpty, !cleanDetails.isEmpty else { return }

        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }

        var payload: [String: Any] = [
            "target_type": "order_complaint",
            "reason": category,
            "subject": cleanSubject,
            "description": cleanDetails,
            "message": "[\(category)] \(cleanSubject)\n\(cleanDetails)"
        ]
        if let oid = Int(orderReference.trimmingCharacters(in: .whitespacesAndNewlines)), oid > 0 {
            payload["target_id"] = oid
            payload["order_id"] = oid
        }

        do {
            let res = try await api.post("/user/report", payload)
            let msg = res.string("message").isEmpty
                ? "Your complaint has been submitted. Our resolution team will respond shortly."
                : res.string("message")
            dismiss()
            onSubmitted(msg)
        } catch {
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }
}
