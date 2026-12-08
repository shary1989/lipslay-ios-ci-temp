import SwiftUI

// MARK: - Models (`TasksScreen.kt` + `PostTaskScreen.kt` Parity)

struct CustomTaskQuoteItem: Identifiable {
    let id: Int
    let serviceId: Int
    let serviceName: String
    let detail: String
    let location: String
    let budgetMin: Double
    let budgetMax: Double
    let status: String
    let dateText: String
    let offersCount: Int
}

struct TaskBidOfferItem: Identifiable {
    let id: Int
    let specialistId: Int
    let specialistName: String
    let specialistAvatar: String
    let specialistRating: String
    let amountAed: Double
    let message: String
    let status: String
}

// MARK: - ViewModel (`GET/POST /account/tasks` with `service_id`, `service_name`, `detail`, `location`, `budget_min`, `budget_max`)

@MainActor
final class PostTaskViewModel: ObservableObject {
    @Published var selectedServiceId: Int = 101
    @Published var selectedServiceName: String = "Bridal & Event Glam"
    @Published var locationText: String = SessionStore.shared.selectedCityDisplayName
    @Published var budgetMinText: String = "350"
    @Published var budgetMaxText: String = "800"
    @Published var preferredDate: Date = Date().addingTimeInterval(86400)
    @Published var guestsCount: Int = 2
    @Published var detail: String = ""

    @Published var serviceChoices: [(id: Int, name: String)] = [
        (101, "Bridal & Event Glam"),
        (102, "Group Party / Henna Night"),
        (103, "Full Day VIP Home Spa"),
        (104, "Corporate / Photoshoot Stylist"),
        (105, "Monthly Family Salon Package")
    ]

    @Published var tasks: [CustomTaskQuoteItem] = []
    @Published var isSubmitting = false
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var successMessage: String?

    private let api = AppEnvironment.shared.api

    func loadCatalogServicesAndTasks() async {
        isLoading = true
        defer { isLoading = false }

        if let catObj = try? await api.get("/search?city=\(SessionStore.shared.selectedCity)&per_page=20", ttlSeconds: 120) {
            let svcs = !catObj.jsonArray("services").isEmpty ? catObj.jsonArray("services") : catObj.jsonArray("results")
            let mapped: [(id: Int, name: String)] = svcs.compactMap { s in
                let id = s.int("id")
                let nm = s.string("name", default: s.string("title"))
                return (id > 0 && !nm.isEmpty) ? (id: id, name: nm) : nil
            }
            if !mapped.isEmpty {
                serviceChoices = mapped
                if let first = mapped.first, !mapped.contains(where: { $0.id == selectedServiceId }) {
                    selectedServiceId = first.id
                    selectedServiceName = first.name
                }
            }
        }

        if let root = try? await api.get("/account/tasks") {
            let rows = !root.jsonArray("tasks").isEmpty ? root.jsonArray("tasks") : root.jsonArray("data")
            tasks = rows.enumerated().map { idx, r in
                let id = r.int("id", default: r.int("task_id", default: 300 + idx))
                let sId = r.int("service_id", default: 101)
                let sName = !r.string("service_name").isEmpty
                    ? r.string("service_name")
                    : (!r.string("title").isEmpty ? r.string("title") : r.string("category", default: "Custom Beauty Task"))
                let det = !r.string("detail").isEmpty ? r.string("detail") : r.string("description")
                let loc = !r.string("location").isEmpty ? r.string("location") : r.string("city", default: SessionStore.shared.selectedCityDisplayName)
                let bMin = r.double("budget_min", default: r.double("budget", default: 300))
                let bMax = r.double("budget_max", default: max(bMin, r.double("budget", default: bMin)))
                return CustomTaskQuoteItem(
                    id: id,
                    serviceId: sId,
                    serviceName: sName,
                    detail: det,
                    location: loc,
                    budgetMin: bMin,
                    budgetMax: bMax,
                    status: r.string("status", default: "open"),
                    dateText: r.string("preferred_date", default: r.string("created_at", default: "Upcoming")),
                    offersCount: r.int("bids_count", default: r.int("offers_count", default: r.jsonArray("bids").count))
                )
            }
        }
    }

    func submitCustomTask() async {
        guard SessionStore.shared.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return
        }
        let cleanDetail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanLoc = locationText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanDetail.isEmpty else {
            errorMessage = "Please describe your custom event, timing, or service preferences."
            return
        }
        guard !cleanLoc.isEmpty else {
            errorMessage = "Please enter your UAE neighborhood / location."
            return
        }

        let bMin = max(50, Double(budgetMinText) ?? 350)
        let bMax = max(bMin, Double(budgetMaxText) ?? bMin)

        isSubmitting = true
        errorMessage = nil
        successMessage = nil
        defer { isSubmitting = false }

        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"

        let payload: [String: Any] = [
            "service_id": selectedServiceId,
            "service_name": selectedServiceName,
            "title": selectedServiceName,
            "detail": cleanDetail,
            "description": cleanDetail,
            "location": cleanLoc,
            "city": SessionStore.shared.selectedCity,
            "budget_min": bMin,
            "budget_max": bMax,
            "budget": bMax,
            "guests_count": guestsCount,
            "preferred_date": fmt.string(from: preferredDate)
        ]

        do {
            let res = try await api.post("/account/tasks", payload)
            successMessage = res.string("message").isEmpty
                ? "Task broadcasted! Verified UAE specialists can now submit custom offers."
                : res.string("message")
            detail = ""
            await loadCatalogServicesAndTasks()
        } catch {
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }
}

// MARK: - Main Post Task + Tasks Board Container

struct PostTaskView: View {
    @StateObject private var vm = PostTaskViewModel()
    @Environment(\.dismiss) private var dismiss
    @State private var activeMode: Int = 0 // 0 = Post New Task, 1 = Tasks Board & Offers

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Mode", selection: $activeMode) {
                    Text("Post Custom Task").tag(0)
                    Text("Tasks Board (\(vm.tasks.count))").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if activeMode == 0 {
                    postFormView
                } else {
                    TasksBoardView(vm: vm)
                }
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Custom Tasks & Bids")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                        .foregroundStyle(LipslayPalette.coral)
                }
            }
            .task {
                await vm.loadCatalogServicesAndTasks()
            }
        }
    }

    private var postFormView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Custom Bridal, Henna & Group Sanctuary", systemImage: "wand.and.stars")
                        .font(.caption.weight(.heavy))
                        .foregroundStyle(LipslayPalette.luxeGoldChampagne)
                    Text("Post Your Requirements & Compare Specialist Bids")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text("Receive competitive offers from verified specialists across \(SessionStore.shared.selectedCityDisplayName) and accept 1-tap into Booking.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.88))
                }
                .padding(18)
                .background(
                    LinearGradient(colors: [LipslayPalette.coral, Color(hex: 0x380A21)], startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

                if let msg = vm.successMessage {
                    HStack {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(LipslayPalette.emerald)
                        Text(msg).font(.caption.weight(.semibold)).foregroundStyle(LipslayPalette.ink)
                        Spacer()
                    }
                    .padding(12)
                    .background(LipslayPalette.emerald.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                if let err = vm.errorMessage {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(LipslayPalette.danger)
                }

                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Select Service Type")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LipslayPalette.mute)
                        Menu {
                            ForEach(vm.serviceChoices, id: \.id) { choice in
                                Button(choice.name) {
                                    vm.selectedServiceId = choice.id
                                    vm.selectedServiceName = choice.name
                                }
                            }
                        } label: {
                            HStack {
                                Text(vm.selectedServiceName)
                                    .foregroundStyle(LipslayPalette.ink)
                                Spacer()
                                Image(systemName: "chevron.down")
                                    .foregroundStyle(LipslayPalette.mute)
                            }
                            .padding(12)
                            .background(LipslayPalette.pageBg)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("UAE Doorstep Location / Area")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LipslayPalette.mute)
                        TextField("e.g. Dubai Marina, Al Reem Island, Al Majaz", text: $vm.locationText)
                            .padding(12)
                            .background(LipslayPalette.pageBg)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Min Budget (AED)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(LipslayPalette.mute)
                            TextField("350", text: $vm.budgetMinText)
                                .keyboardType(.numberPad)
                                .padding(12)
                                .background(LipslayPalette.pageBg)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Max Budget (AED)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(LipslayPalette.mute)
                            TextField("800", text: $vm.budgetMaxText)
                                .keyboardType(.numberPad)
                                .padding(12)
                                .background(LipslayPalette.pageBg)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }

                    Stepper("Guests / Clients: \(vm.guestsCount)", value: $vm.guestsCount, in: 1...30)
                        .font(.subheadline.weight(.semibold))

                    DatePicker("Preferred Date", selection: $vm.preferredDate, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                        .font(.subheadline.weight(.semibold))

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Detailed Requirements")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LipslayPalette.mute)
                        TextField("Share preferred looks, timing, brands, or special notes…", text: $vm.detail, axis: .vertical)
                            .lineLimit(3...6)
                            .padding(12)
                            .background(LipslayPalette.pageBg)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    LipslayPrimaryButton(
                        title: "Post Custom Task",
                        icon: "paperplane.fill",
                        busy: vm.isSubmitting
                    ) {
                        Task {
                            await vm.submitCustomTask()
                            if vm.errorMessage == nil {
                                activeMode = 1
                            }
                        }
                    }
                }
                .padding(18)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

// MARK: - Tasks Board View (`TasksBoardView`)

struct TasksBoardView: View {
    @ObservedObject var vm: PostTaskViewModel

    var body: some View {
        ScrollView {
            if vm.isLoading && vm.tasks.isEmpty {
                ProgressView().padding(.top, 44)
            } else if vm.tasks.isEmpty {
                LipslayEmptyState(
                    icon: "doc.text.magnifyingglass",
                    title: "No Active Tasks Yet",
                    subtitle: "Post a custom Bridal, Group Glam, or Home Spa task to receive live bids from verified specialists."
                )
                .padding(.top, 36)
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(vm.tasks) { task in
                        NavigationLink {
                            TaskDetailView(task: task)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(task.serviceName)
                                        .font(.titleSmall)
                                        .foregroundStyle(LipslayPalette.ink)
                                    Spacer()
                                    StatusPill(status: task.status)
                                }
                                if !task.detail.isEmpty {
                                    Text(task.detail)
                                        .font(.caption)
                                        .foregroundStyle(LipslayPalette.mute)
                                        .lineLimit(2)
                                }
                                HStack {
                                    Label(task.location, systemImage: "mappin.and.ellipse")
                                        .font(.caption2)
                                        .foregroundStyle(LipslayPalette.mute)
                                    Spacer()
                                    Text("AED \(Int(task.budgetMin))–\(Int(task.budgetMax))")
                                        .font(.subheadline.weight(.heavy))
                                        .foregroundStyle(LipslayPalette.coral)
                                }
                                HStack {
                                    Text("\(task.offersCount) specialist offer(s)")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(LipslayPalette.navBlue)
                                    Spacer()
                                    Text("View Bids →")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(LipslayPalette.navBlue)
                                }
                            }
                            .padding(14)
                            .background(LipslayPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
        }
        .refreshable {
            await vm.loadCatalogServicesAndTasks()
        }
    }
}

// MARK: - Task Detail View (`bids` + `accept-bid` -> `BookingWizardView` + `MakeOfferView`)

struct TaskDetailView: View {
    let task: CustomTaskQuoteItem

    @State private var bids: [TaskBidOfferItem] = []
    @State private var isLoading = true
    @State private var acceptingBidId: Int?
    @State private var showMakeOfferSheet = false
    @State private var showBookingWizard = false
    @State private var statusBanner: String?
    @State private var statusBannerIsError = false

    private let api = AppEnvironment.shared.api

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(task.serviceName)
                            .font(.headlineSmall)
                            .foregroundStyle(LipslayPalette.ink)
                        Spacer()
                        StatusPill(status: task.status)
                    }
                    Text("Budget: AED \(Int(task.budgetMin)) – AED \(Int(task.budgetMax)) • \(task.location)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(LipslayPalette.coral)
                    if !task.detail.isEmpty {
                        Text(task.detail)
                            .font(.bodySmall)
                            .foregroundStyle(LipslayPalette.body)
                    }

                    Button {
                        showMakeOfferSheet = true
                    } label: {
                        Label("Submit / Counter Offer", systemImage: "tag.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(LipslayPalette.navBlue)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(LipslayPalette.pageBg)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(16)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 16))

                if let statusBanner {
                    Text(statusBanner)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(statusBannerIsError ? LipslayPalette.danger : LipslayPalette.emerald)
                }

                Text("Specialist Bids & Proposals (\(bids.count))")
                    .font(.titleMedium)
                    .foregroundStyle(LipslayPalette.ink)

                if isLoading && bids.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 20)
                } else if bids.isEmpty {
                    LipslayEmptyState(
                        icon: "person.2.wave.2",
                        title: "Awaiting Specialist Offers",
                        subtitle: "Verified specialists in \(task.location) are reviewing your request."
                    )
                } else {
                    ForEach(bids) { bid in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 10) {
                                LipslayAsyncImage(path: bid.specialistAvatar)
                                    .frame(width: 46, height: 46)
                                    .clipShape(Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(bid.specialistName)
                                        .font(.titleSmall)
                                        .foregroundStyle(LipslayPalette.ink)
                                    Text("★ \(bid.specialistRating) • Verified Specialist")
                                        .font(.caption2)
                                        .foregroundStyle(LipslayPalette.mute)
                                }
                                Spacer()
                                Text("AED \(Money.format(bid.amountAed))")
                                    .font(.titleMedium)
                                    .foregroundStyle(LipslayPalette.coral)
                            }
                            if !bid.message.isEmpty {
                                Text(bid.message)
                                    .font(.bodySmall)
                                    .foregroundStyle(LipslayPalette.body)
                            }
                            LipslayPrimaryButton(
                                title: "Accept Bid & Proceed to Booking",
                                icon: "checkmark.seal.fill",
                                busy: acceptingBidId == bid.id
                            ) {
                                Task { await acceptBidAndOpenBooking(bid) }
                            }
                        }
                        .padding(14)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                }
            }
            .padding(16)
        }
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .navigationTitle("Task Details")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showMakeOfferSheet) {
            MakeOfferView(taskId: task.id, defaultAmount: task.budgetMax) {
                Task { await loadTaskBids() }
            }
        }
        .sheet(isPresented: $showBookingWizard) {
            BookingWizardView()
        }
        .task {
            await loadTaskBids()
        }
    }

    private func loadTaskBids() async {
        isLoading = true
        defer { isLoading = false }
        if let res = try? await api.get("/account/tasks/\(task.id)") {
            let rawBids = !res.jsonArray("bids").isEmpty
                ? res.jsonArray("bids")
                : (!res.json("task").jsonArray("bids").isEmpty ? res.json("task").jsonArray("bids") : res.jsonArray("offers"))
            bids = rawBids.enumerated().map { idx, b in
                let staff = b.json("staff").raw != nil ? b.json("staff") : b.json("user")
                return TaskBidOfferItem(
                    id: b.int("id", default: 100 + idx),
                    specialistId: b.int("staff_id", default: b.int("user_id", default: staff.int("id"))),
                    specialistName: !staff.string("name").isEmpty ? staff.string("name") : b.string("specialist_name", default: "Verified Specialist"),
                    specialistAvatar: !staff.string("avatar").isEmpty ? staff.string("avatar") : b.string("avatar"),
                    specialistRating: staff.string("rating", default: "4.9"),
                    amountAed: b.double("amount", default: b.double("price", default: task.budgetMin)),
                    message: b.string("message", default: b.string("note")),
                    status: b.string("status", default: "pending")
                )
            }
        }
    }

    private func acceptBidAndOpenBooking(_ bid: TaskBidOfferItem) async {
        acceptingBidId = bid.id
        statusBanner = nil
        statusBannerIsError = false
        defer { acceptingBidId = nil }

        do {
            _ = try await api.post("/account/tasks/\(task.id)/accept-bid", ["bid_id": bid.id])

            // Seed accepted custom offer into BookingDraftStore -> BookingWizardView
            BookingDraftStore.shared.clear()
            BookingDraftStore.shared.add(
                service: LipslayJSON([
                    "id": max(1, task.serviceId),
                    "name": task.serviceName,
                    "price": bid.amountAed
                ]),
                expertId: bid.specialistId > 0 ? bid.specialistId : nil,
                expertName: bid.specialistName
            )
            statusBanner = "Bid accepted! Proceeding to schedule & checkout."
            showBookingWizard = true
        } catch {
            statusBannerIsError = true
            statusBanner = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }
}

// MARK: - Make Offer / Counter-Offer Sheet (`MakeOfferView`)

struct MakeOfferView: View {
    let taskId: Int
    let defaultAmount: Double
    let onSubmitted: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var amountText: String = ""
    @State private var noteText: String = ""
    @State private var isSubmitting = false
    @State private var errorText: String?

    private let api = AppEnvironment.shared.api

    var body: some View {
        NavigationStack {
            Form {
                Section("Offer Amount (AED)") {
                    TextField("Amount in AED", text: $amountText)
                        .keyboardType(.decimalPad)
                }
                Section("Proposal Details") {
                    TextField("Describe what is included, duration, and products…", text: $noteText, axis: .vertical)
                        .lineLimit(3...6)
                }
                if let errorText {
                    Section {
                        Text(errorText).foregroundStyle(LipslayPalette.danger).font(.caption)
                    }
                }
                Section {
                    LipslayPrimaryButton(title: "Send Offer", icon: "paperplane.fill", busy: isSubmitting) {
                        Task { await submitOffer() }
                    }
                }
            }
            .navigationTitle("Make an Offer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                if amountText.isEmpty {
                    amountText = String(format: "%.0f", defaultAmount)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func submitOffer() async {
        let val = Double(amountText.trimmingCharacters(in: .whitespaces)) ?? 0
        guard val > 0 else {
            errorText = "Please enter a valid AED offer amount."
            return
        }
        isSubmitting = true
        defer { isSubmitting = false }
        let payload: [String: Any] = [
            "task_id": taskId,
            "amount": val,
            "price": val,
            "message": noteText,
            "note": noteText
        ]
        do {
            _ = try await api.post("/account/tasks/\(taskId)/offer", payload)
            onSubmitted()
            dismiss()
        } catch {
            errorText = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }
}
