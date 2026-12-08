import SwiftUI
import UIKit

// MARK: - Agency Team & Dispatch Hub (Specialists | Dispatch | Team Chat)

struct StaffAgencyTeamView: View {
    var embedded: Bool = false

    @State private var isLoading = true
    @State private var isAgencyOwner = false
    @State private var canManageTeam = false
    @State private var canDispatchOrders = false
    @State private var agencyName = ""
    @State private var specialists: [[String: Any]] = []
    @State private var assignableOrders: [[String: Any]] = []

    @State private var selectedTab = 0 // 0 = Specialists, 1 = Dispatch, 2 = Team Chat
    @State private var errorMessage: String?
    @State private var infoMessage: String?

    @State private var busySpecialistIds: Set<Int> = []
    @State private var busyOrderId: Int? = nil

    @State private var showAddSpecialistSheet = false
    @State private var createdInviteInfo: StaffAgencyInviteResult? = nil
    @State private var pendingInviteInfo: StaffAgencyInviteResult? = nil
    @State private var copiedInvite = false

    @State private var specialistToRemove: [String: Any]? = nil
    @State private var orderToAssign: [String: Any]? = nil
    @State private var activeConversation: StaffChatConversationItem? = nil

    private var activeSpecialists: [[String: Any]] {
        specialists.filter { $0.bool("is_active", fallback: true) && $0.int("user_id") > 0 }
    }

    var body: some View {
        Group {
            if isLoading {
                VStack(spacing: 12) {
                    Spacer()
                    ProgressView().tint(StaffPalette.coral)
                    Text("Loading team & dispatch...")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(StaffTheme.background.ignoresSafeArea())
            } else if !isAgencyOwner {
                VStack(spacing: 0) {
                    if let err = errorMessage {
                        errorBanner(err)
                    }
                    StaffTeamDirectoryView(embedded: true)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(StaffTheme.background.ignoresSafeArea())
            } else {
                VStack(spacing: 0) {
                    if let err = errorMessage {
                        errorBanner(err)
                    }
                    if let info = infoMessage {
                        infoBanner(info)
                    }

                    ownerTabPicker

                    if selectedTab == 0 {
                        specialistsTabView
                    } else if selectedTab == 1 {
                        dispatchTabView
                    } else {
                        StaffTeamDirectoryView(embedded: true)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(StaffTheme.background.ignoresSafeArea())
            }
        }
        .modifier(StaffAgencyNavTitleModifier(
            embedded: embedded,
            title: isAgencyOwner ? (agencyName.isEmpty ? "Agency Team & Dispatch" : agencyName) : "Team Chat Directory"
        ))
        .navigationDestination(item: $activeConversation) { conv in
            StaffChatThreadView(conversation: conv)
        }
        .sheet(isPresented: $showAddSpecialistSheet, onDismiss: {
            // Present the invite card only after the Add sheet has fully dismissed (avoids dropped presentation).
            if let invite = pendingInviteInfo {
                pendingInviteInfo = nil
                copiedInvite = false
                createdInviteInfo = invite
            }
        }) {
            StaffAddAgencySpecialistSheet { message, invite in
                infoMessage = message
                errorMessage = nil
                if let invite {
                    pendingInviteInfo = invite
                }
                Task { await loadTeamData(showSpinner: false) }
            }
        }
        .sheet(item: $createdInviteInfo) { invite in
            StaffAgencyInviteCardSheet(invite: invite, copied: $copiedInvite)
        }
        .sheet(item: Binding(
            get: { orderToAssign.map { StaffIdentifiableOrder(dict: $0) } },
            set: { if $0 == nil { orderToAssign = nil } }
        )) { wrapped in
            StaffAssignOrderSpecialistSheet(
                order: wrapped.dict,
                activeSpecialists: activeSpecialists,
                busyOrderId: busyOrderId
            ) { staffUserId in
                Task { await assignOrder(orderId: wrapped.id, staffUserId: staffUserId) }
            }
        }
        .confirmationDialog(
            "Remove Specialist?",
            isPresented: Binding(
                get: { specialistToRemove != nil },
                set: { if !$0 { specialistToRemove = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let sp = specialistToRemove {
                let uid = sp.int("user_id")
                let name = sp.string("name", fallback: "this specialist")
                Button("Remove \(name)", role: .destructive) {
                    specialistToRemove = nil
                    Task { await removeSpecialist(userId: uid) }
                }
                Button("Cancel", role: .cancel) {
                    specialistToRemove = nil
                }
            }
        } message: {
            if let sp = specialistToRemove {
                let name = sp.string("name", fallback: "this specialist")
                Text("Remove \(name) from your agency roster? Their completed order history remains preserved.")
            }
        }
        .task {
            await loadTeamData(showSpinner: true)
        }
    }

    // MARK: - Owner Tab Picker

    private var ownerTabPicker: some View {
        HStack(spacing: 8) {
            ownerTabButton(index: 0, title: "Specialists (\(specialists.count))")
            ownerTabButton(index: 1, title: "Dispatch (\(assignableOrders.count))")
            ownerTabButton(index: 2, title: "Team Chat")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func ownerTabButton(index: Int, title: String) -> some View {
        let selected = selectedTab == index
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                selectedTab = index
            }
        } label: {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(selected ? .white : StaffTheme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .padding(.horizontal, 6)
                .background(selected ? StaffPalette.coral : StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(selected ? StaffPalette.coral : StaffTheme.border, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Tab 1: Specialists

    private var specialistsTabView: some View {
        ScrollView {
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(agencyName.isEmpty ? "Agency Roster" : agencyName)
                            .font(.subheadline.weight(.heavy))
                            .foregroundStyle(StaffTheme.ink)
                        Text("\(specialists.count) team member\(specialists.count == 1 ? "" : "s")")
                            .font(.caption)
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                    Spacer()
                    if canManageTeam {
                        Button {
                            showAddSpecialistSheet = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "person.badge.plus")
                                Text("Add Specialist")
                                    .fontWeight(.bold)
                            }
                            .font(.caption)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(StaffPalette.coral)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)

                if specialists.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "person.3.fill")
                            .font(.system(size: 38))
                            .foregroundStyle(StaffTheme.textMuted)
                        Text("No specialists in your agency yet")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        if canManageTeam {
                            Text("Tap Add Specialist to register a team member and generate their Lipslay Partner App invite.")
                                .font(.caption)
                                .foregroundStyle(StaffTheme.textMuted)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .padding(28)
                    .frame(maxWidth: .infinity)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))
                    .padding(.horizontal, 16)
                } else {
                    ForEach(Array(specialists.enumerated()), id: \.offset) { _, sp in
                        specialistCard(sp)
                    }
                }
            }
            .padding(.bottom, 24)
        }
        .refreshable {
            await loadTeamData(showSpinner: false)
        }
    }

    private func specialistCard(_ sp: [String: Any]) -> some View {
        let uid = sp.int("user_id")
        let name = sp.string("name", fallback: "Specialist")
        let phone = sp.string("phone")
        let designation = sp.string("designation")
        let roleLabel = sp.string("role_label")
        let statusText = sp.string("status")
        let isActive = sp.bool("is_active", fallback: statusText.lowercased() != "paused" && statusText.lowercased() != "inactive")
        let isOnline = sp.bool("is_online")
        let activeOrders = sp.int("active_orders_count")
        let commission = sp.double("commission")
        let avatarUrl = sp.string("avatar_url", fallback: sp.string("avatar"))
        let isBusy = busySpecialistIds.contains(uid)

        let subtitleParts = [designation, roleLabel].filter { !$0.isEmpty }
        let subtitle = subtitleParts.isEmpty ? "Salon Specialist" : subtitleParts.joined(separator: " • ")

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ZStack(alignment: .bottomTrailing) {
                    StaffAvatarView(url: avatarUrl, name: name, size: 48)
                    Circle()
                        .fill(isOnline ? StaffPalette.emerald : StaffTheme.textMuted.opacity(0.6))
                        .frame(width: 12, height: 12)
                        .overlay(Circle().stroke(StaffTheme.surface, lineWidth: 2))
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(name)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                        .lineLimit(1)
                    if !phone.isEmpty {
                        Text(phone)
                            .font(.caption2)
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                }

                Spacer()

                Text(statusText.isEmpty ? (isActive ? "Active" : "Paused") : statusText.capitalized)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(isActive ? StaffPalette.emerald : StaffPalette.amber)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background((isActive ? StaffPalette.emerald : StaffPalette.amber).opacity(0.14))
                    .clipShape(Capsule())
            }

            HStack(spacing: 12) {
                Label("\(activeOrders) active booking\(activeOrders == 1 ? "" : "s")", systemImage: "calendar.badge.clock")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(StaffTheme.textMuted)

                if commission > 0 {
                    Text("•")
                        .font(.caption2)
                        .foregroundStyle(StaffTheme.textMuted)
                    Text("Comm: \(Self.formatNumber(commission))%")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(StaffTheme.gold)
                }

                Spacer()
            }

            HStack(spacing: 8) {
                if uid > 0 {
                    Button {
                        Task {
                            let conv = await StaffChatResolution.openDirectChat(
                                targetUserId: uid,
                                fallbackTitle: name,
                                fallbackPhone: phone,
                                role: roleLabel.isEmpty ? designation : roleLabel
                            )
                            activeConversation = conv
                        }
                    } label: {
                        Label("Chat", systemImage: "bubble.left.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffPalette.navBlue)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(StaffPalette.navBlue.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if canManageTeam && uid > 0 {
                    Button {
                        Task { await toggleSpecialistStatus(userId: uid) }
                    } label: {
                        HStack(spacing: 5) {
                            if isBusy {
                                ProgressView().scaleEffect(0.75)
                            } else {
                                Image(systemName: isActive ? "pause.circle.fill" : "play.circle.fill")
                                Text(isActive ? "Pause" : "Activate")
                            }
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(isActive ? StaffPalette.amber : StaffPalette.emerald)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background((isActive ? StaffPalette.amber : StaffPalette.emerald).opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .disabled(isBusy)

                    Button {
                        specialistToRemove = sp
                    } label: {
                        Image(systemName: "trash.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffPalette.danger)
                            .padding(8)
                            .background(StaffPalette.danger.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .disabled(isBusy)
                }
            }
        }
        .padding(14)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))
        .padding(.horizontal, 16)
    }

    // MARK: - Tab 2: Dispatch

    private var dispatchTabView: some View {
        ScrollView {
            VStack(spacing: 12) {
                if assignableOrders.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "calendar.badge.exclamationmark")
                            .font(.system(size: 38))
                            .foregroundStyle(StaffTheme.textMuted)
                        Text("No assignable agency bookings right now")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Text("Active agency orders that can be dispatched to specialists will appear here.")
                            .font(.caption)
                            .foregroundStyle(StaffTheme.textMuted)
                            .multilineTextAlignment(.center)
                    }
                    .padding(28)
                    .frame(maxWidth: .infinity)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                } else {
                    ForEach(Array(assignableOrders.enumerated()), id: \.offset) { _, order in
                        dispatchOrderCard(order)
                    }
                    .padding(.top, 4)
                }
            }
            .padding(.bottom, 24)
        }
        .refreshable {
            await loadTeamData(showSpinner: false)
        }
    }

    private func dispatchOrderCard(_ order: [String: Any]) -> some View {
        let orderId = order.int("id")
        let status = order.string("status", fallback: "Pending")
        let date = order.string("date")
        let timeSlot = order.string("time_slot")
        let area = order.string("area")
        let totalAmount = order.double("total_amount")
        let assignedStaffId = order.int("assigned_staff_id")
        let assignedName = order.string("assigned_staff_name", fallback: "Unassigned")
        let summary = order.string("services_summary", fallback: "Service Booking")
        let isBusy = busyOrderId == orderId

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                Text("Order #\(orderId)")
                    .font(.subheadline.weight(.heavy))
                    .foregroundStyle(StaffTheme.ink)
                Spacer()
                StaffStatusBadge(status: status)
            }

            Text(summary)
                .font(.caption.weight(.semibold))
                .foregroundStyle(StaffTheme.ink)
                .lineLimit(2)

            VStack(alignment: .leading, spacing: 4) {
                if !date.isEmpty || !timeSlot.isEmpty {
                    Label("\(date)\(date.isEmpty || timeSlot.isEmpty ? "" : " • ")\(timeSlot)", systemImage: "clock.fill")
                        .font(.caption2)
                        .foregroundStyle(StaffTheme.textMuted)
                }
                if !area.isEmpty {
                    Label(area, systemImage: "mappin.and.ellipse")
                        .font(.caption2)
                        .foregroundStyle(StaffTheme.textMuted)
                }
            }

            Divider()
                .background(StaffTheme.border)

            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Assigned Specialist")
                        .font(.caption2)
                        .foregroundStyle(StaffTheme.textMuted)
                    Text(assignedStaffId > 0 || !assignedName.isEmpty ? assignedName : "Unassigned")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(assignedStaffId > 0 ? StaffPalette.emerald : StaffPalette.amber)
                }

                Spacer()

                if totalAmount > 0 {
                    Text("AED \(Self.formatNumber(totalAmount))")
                        .font(.caption.weight(.heavy))
                        .foregroundStyle(StaffTheme.gold)
                }

                if canDispatchOrders {
                    Button {
                        errorMessage = nil
                        orderToAssign = order
                    } label: {
                        HStack(spacing: 5) {
                            if isBusy {
                                ProgressView().tint(.white).scaleEffect(0.75)
                            } else {
                                Image(systemName: "person.fill.checkmark")
                                Text(assignedStaffId > 0 ? "Reassign" : "Assign")
                            }
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(StaffPalette.coral)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isBusy)
                }
            }
        }
        .padding(14)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))
        .padding(.horizontal, 16)
    }

    // MARK: - Banners

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(StaffPalette.danger)
            Text(message)
                .font(.caption.weight(.semibold))
                .foregroundStyle(StaffPalette.danger)
            Spacer()
            Button {
                errorMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(StaffPalette.danger)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(StaffPalette.danger.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private func infoBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(StaffPalette.emerald)
            Text(message)
                .font(.caption.weight(.semibold))
                .foregroundStyle(StaffPalette.emerald)
            Spacer()
            Button {
                infoMessage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(StaffPalette.emerald)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(StaffPalette.emerald.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    // MARK: - Networking

    @MainActor
    private func loadTeamData(showSpinner: Bool) async {
        if showSpinner { isLoading = true }
        do {
            let res = try await StaffAPIClient.shared.get("partner/agency/team")
            if res["ok"] != nil && !res.bool("ok") {
                let msg = res.string("message")
                if !msg.isEmpty { errorMessage = msg }
                isAgencyOwner = false
                isLoading = false
                return
            }

            if res.bool("is_agency_owner") {
                isAgencyOwner = true
                canManageTeam = res.bool("can_manage_team")
                canDispatchOrders = res.bool("can_dispatch_orders")
                agencyName = res.string("agency_name")
                specialists = res.dictArray("specialists")
                assignableOrders = res.dictArray("assignable_orders")
            } else {
                isAgencyOwner = false
            }
        } catch let err as StaffApiError where err.code == 403 || err.code == 404 {
            // Non-agency users fall back directly to the internal team directory
            isAgencyOwner = false
        } catch {
            errorMessage = (error as? StaffApiError)?.message ?? error.localizedDescription
            isAgencyOwner = false
        }
        isLoading = false
    }

    @MainActor
    private func toggleSpecialistStatus(userId: Int) async {
        guard userId > 0, !busySpecialistIds.contains(userId) else { return }
        busySpecialistIds.insert(userId)
        errorMessage = nil
        infoMessage = nil
        defer { busySpecialistIds.remove(userId) }

        do {
            let res = try await StaffAPIClient.shared.post("partner/agency/team/\(userId)/toggle-status", body: [:])
            if res["ok"] != nil && !res.bool("ok") {
                errorMessage = res.string("message", fallback: "Unable to update specialist status.")
                return
            }
            let newStatus = res.string("status")
            let newIsActive = res.bool("is_active", fallback: newStatus.lowercased() != "paused" && newStatus.lowercased() != "inactive")
            if let idx = specialists.firstIndex(where: { $0.int("user_id") == userId }) {
                var updated = specialists[idx]
                updated["is_active"] = newIsActive
                if !newStatus.isEmpty {
                    updated["status"] = newStatus
                } else {
                    updated["status"] = newIsActive ? "active" : "paused"
                }
                specialists[idx] = updated
            }
            let msg = res.string("message")
            infoMessage = msg.isEmpty ? "Specialist status updated." : msg
        } catch {
            errorMessage = (error as? StaffApiError)?.message ?? error.localizedDescription
        }
    }

    @MainActor
    private func removeSpecialist(userId: Int) async {
        guard userId > 0, !busySpecialistIds.contains(userId) else { return }
        busySpecialistIds.insert(userId)
        errorMessage = nil
        infoMessage = nil
        defer { busySpecialistIds.remove(userId) }

        do {
            let res = try await StaffAPIClient.shared.post("partner/agency/team/\(userId)/remove", body: [:])
            if res["ok"] != nil && !res.bool("ok") {
                errorMessage = res.string("message", fallback: "Unable to remove specialist.")
                return
            }
            specialists.removeAll { $0.int("user_id") == userId }
            let msg = res.string("message")
            infoMessage = msg.isEmpty ? "Specialist removed from agency." : msg
        } catch {
            errorMessage = (error as? StaffApiError)?.message ?? error.localizedDescription
        }
    }

    @MainActor
    private func assignOrder(orderId: Int, staffUserId: Int) async {
        guard orderId > 0, staffUserId > 0, busyOrderId == nil else { return }
        busyOrderId = orderId
        errorMessage = nil
        infoMessage = nil
        defer { busyOrderId = nil }

        do {
            let res = try await StaffAPIClient.shared.post(
                "partner/agency/orders/\(orderId)/assign-specialist",
                body: ["staff_user_id": staffUserId]
            )
            if res["ok"] != nil && !res.bool("ok") {
                errorMessage = res.string("message", fallback: "Unable to assign specialist.")
                orderToAssign = nil
                return
            }
            let assignedId = res.int("assigned_staff_id", fallback: staffUserId)
            let assignedName = res.string("assigned_staff_name")
            if let idx = assignableOrders.firstIndex(where: { $0.int("id") == orderId }) {
                var updated = assignableOrders[idx]
                updated["assigned_staff_id"] = assignedId
                if !assignedName.isEmpty {
                    updated["assigned_staff_name"] = assignedName
                }
                assignableOrders[idx] = updated
            }
            let msg = res.string("message")
            infoMessage = msg.isEmpty ? "Order #\(orderId) assigned." : msg
            orderToAssign = nil
        } catch {
            errorMessage = (error as? StaffApiError)?.message ?? error.localizedDescription
            orderToAssign = nil
        }
    }

    private static func formatNumber(_ value: Double) -> String {
        if value.truncatingRemainder(dividingBy: 1) == 0 {
            return String(Int(value))
        }
        return String(format: "%.2f", value)
    }
}

// MARK: - Supporting Models & Sheets

private struct StaffAgencyNavTitleModifier: ViewModifier {
    let embedded: Bool
    let title: String

    func body(content: Content) -> some View {
        if embedded {
            content
        } else {
            content
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct StaffIdentifiableOrder: Identifiable {
    let dict: [String: Any]
    var id: Int { dict.int("id") }
}

private struct StaffAgencyInviteResult: Identifiable {
    let id = UUID()
    let message: String
    let shareText: String
    let loginIdentifier: String
    let tempPassword: String
}

private struct StaffAddAgencySpecialistSheet: View {
    @Environment(\.dismiss) private var dismiss

    let onAdded: (String, StaffAgencyInviteResult?) -> Void

    @State private var name = ""
    @State private var phone = ""
    @State private var email = ""
    @State private var password = ""
    @State private var designation = ""
    @State private var genderServed = "female"
    @State private var role = "provider"
    @State private var commissionText = ""

    @State private var isSubmitting = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Specialist Details") {
                    TextField("Full Name *", text: $name)
                    TextField("Phone (+971 50 ...)", text: $phone)
                        .keyboardType(.phonePad)
                    TextField("Email Address", text: $email)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password (optional)", text: $password)
                    TextField("Designation (e.g. Nail & Hair Stylist)", text: $designation)
                }

                Section("Clients Served & Role") {
                    Picker("Clients Served", selection: $genderServed) {
                        Text("Ladies Only").tag("female")
                        Text("Men Only").tag("male")
                        Text("Everyone").tag("both")
                    }
                    .pickerStyle(.segmented)

                    Picker("Role", selection: $role) {
                        Text("Specialist (Provider)").tag("provider")
                        Text("Manager").tag("manager")
                    }
                    .pickerStyle(.segmented)

                    HStack {
                        Text("Commission % (0–100)")
                        Spacer()
                        TextField("0", text: $commissionText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                    }
                }

                if let err = errorMessage {
                    Section {
                        Text(err)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(StaffPalette.danger)
                    }
                }

                Section {
                    StaffPrimaryButton(
                        title: "Add Specialist & Generate Invite",
                        icon: "person.badge.plus",
                        busy: isSubmitting
                    ) {
                        Task { await submitMember() }
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            .navigationTitle("Add Specialist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                        .disabled(isSubmitting)
                }
            }
        }
    }

    @MainActor
    private func submitMember() async {
        errorMessage = nil
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPhone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPassword = password.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDesignation = designation.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCommission = commissionText.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !cleanName.isEmpty else {
            errorMessage = "Please enter the specialist's full name."
            return
        }
        guard !cleanPhone.isEmpty || !cleanEmail.isEmpty else {
            errorMessage = "Please provide a phone number and/or email address."
            return
        }

        let commissionVal: Double
        if cleanCommission.isEmpty {
            commissionVal = 0
        } else if let parsed = Double(cleanCommission), parsed >= 0, parsed <= 100 {
            commissionVal = parsed
        } else {
            errorMessage = "Commission must be between 0 and 100."
            return
        }

        var payload: [String: Any] = [
            "name": cleanName,
            "gender_served": genderServed,
            "role": role,
            "commission": commissionVal
        ]
        if !cleanPhone.isEmpty { payload["phone"] = cleanPhone }
        if !cleanEmail.isEmpty { payload["email"] = cleanEmail }
        if !cleanPassword.isEmpty { payload["password"] = cleanPassword }
        if !cleanDesignation.isEmpty { payload["designation"] = cleanDesignation }

        isSubmitting = true
        defer { isSubmitting = false }

        do {
            let res = try await StaffAPIClient.shared.post("partner/agency/team/add-member", body: payload)
            if res["ok"] != nil && !res.bool("ok") {
                errorMessage = res.string("message", fallback: "Could not add specialist.")
                return
            }

            let msg = res.string("message", fallback: "Specialist added to your agency.")
            let inviteDict = res.dict("invite")
            let shareText = inviteDict?.string("share_text") ?? ""
            let loginId = inviteDict?.string("login_identifier") ?? (cleanPhone.isEmpty ? cleanEmail : cleanPhone)
            let tempPass = inviteDict?.string("temp_password") ?? ""

            let inviteResult: StaffAgencyInviteResult? = !shareText.isEmpty
                ? StaffAgencyInviteResult(
                    message: msg,
                    shareText: shareText,
                    loginIdentifier: loginId,
                    tempPassword: tempPass
                )
                : nil

            dismiss()
            onAdded(msg, inviteResult)
        } catch {
            errorMessage = (error as? StaffApiError)?.message ?? error.localizedDescription
        }
    }
}

private struct StaffAgencyInviteCardSheet: View {
    @Environment(\.dismiss) private var dismiss
    let invite: StaffAgencyInviteResult
    @Binding var copied: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.title)
                            .foregroundStyle(StaffPalette.emerald)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Specialist Invite Ready")
                                .font(.headline.weight(.heavy))
                                .foregroundStyle(StaffTheme.ink)
                            Text(invite.message)
                                .font(.caption)
                                .foregroundStyle(StaffTheme.textMuted)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        if !invite.loginIdentifier.isEmpty {
                            Text("Login ID: \(invite.loginIdentifier)")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(StaffTheme.ink)
                        }
                        if !invite.tempPassword.isEmpty {
                            Text("Starter Password: \(invite.tempPassword)")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(StaffPalette.coral)
                        }
                        Text(invite.shareText)
                            .font(.caption)
                            .foregroundStyle(StaffTheme.ink)
                            .textSelection(.enabled)
                            .padding(.top, 4)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(StaffTheme.border, lineWidth: 1))

                    HStack(spacing: 12) {
                        ShareLink(item: invite.shareText) {
                            HStack(spacing: 6) {
                                Image(systemName: "square.and.arrow.up")
                                Text("Share Invite")
                                    .fontWeight(.bold)
                            }
                            .font(.subheadline)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(StaffPalette.coral)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }

                        Button {
                            UIPasteboard.general.string = invite.shareText
                            copied = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                Text(copied ? "Copied!" : "Copy")
                                    .fontWeight(.bold)
                            }
                            .font(.subheadline)
                            .foregroundStyle(StaffTheme.ink)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(StaffTheme.surface)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(StaffTheme.border, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
                .padding(20)
            }
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationTitle("Invite Credentials")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct StaffAssignOrderSpecialistSheet: View {
    @Environment(\.dismiss) private var dismiss

    let order: [String: Any]
    let activeSpecialists: [[String: Any]]
    let busyOrderId: Int?
    let onSelectSpecialist: (Int) -> Void

    var body: some View {
        let orderId = order.int("id")
        let isBusy = busyOrderId == orderId

        NavigationStack {
            VStack(spacing: 12) {
                if activeSpecialists.isEmpty {
                    Spacer()
                    VStack(spacing: 10) {
                        Image(systemName: "person.crop.circle.badge.exclamationmark")
                            .font(.system(size: 38))
                            .foregroundStyle(StaffTheme.textMuted)
                        Text("No active specialists available")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Text("Activate or add a specialist in the Specialists tab before dispatching orders.")
                            .font(.caption)
                            .foregroundStyle(StaffTheme.textMuted)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }
                    Spacer()
                } else {
                    ScrollView {
                        VStack(spacing: 10) {
                            Text("Select an active specialist for Order #\(orderId):")
                                .font(.caption)
                                .foregroundStyle(StaffTheme.textMuted)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16)

                            ForEach(Array(activeSpecialists.enumerated()), id: \.offset) { _, sp in
                                let uid = sp.int("user_id")
                                let name = sp.string("name", fallback: "Specialist")
                                let designation = sp.string("designation", fallback: sp.string("role_label", fallback: "Specialist"))
                                let activeCount = sp.int("active_orders_count")

                                Button {
                                    onSelectSpecialist(uid)
                                } label: {
                                    HStack(spacing: 12) {
                                        StaffAvatarView(url: sp.string("avatar_url"), name: name, size: 42)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(name)
                                                .font(.subheadline.weight(.bold))
                                                .foregroundStyle(StaffTheme.ink)
                                            Text("\(designation) • \(activeCount) active")
                                                .font(.caption)
                                                .foregroundStyle(StaffTheme.textMuted)
                                        }
                                        Spacer()
                                        if isBusy {
                                            ProgressView()
                                        } else {
                                            Text("Assign")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(StaffPalette.coral)
                                        }
                                    }
                                    .padding(12)
                                    .background(StaffTheme.surface)
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(StaffTheme.border, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .disabled(isBusy)
                                .padding(.horizontal, 16)
                            }
                        }
                        .padding(.vertical, 12)
                    }
                }
            }
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationTitle("Dispatch Order #\(orderId)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                        .disabled(isBusy)
                }
            }
        }
    }
}
