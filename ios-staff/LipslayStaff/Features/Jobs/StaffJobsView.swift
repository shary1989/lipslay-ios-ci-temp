import SwiftUI
import UIKit
import PhotosUI

struct StaffJobsView: View {
    @Environment(StaffAuthStore.self) private var auth
    @State private var selectedFilter = "Active"
    @State private var searchText = ""
    @State private var jobs: [[String: Any]] = []
    @State private var isLoading = true
    @State private var activeChatConversation: StaffChatConversationItem?
    @State private var showAddBookingSheet = false
    @State private var navPickerOrder: [String: Any]?

    private let filters = ["Active", "Completed", "Cancelled", "All"]

    private var filteredJobs: [[String: Any]] {
        jobs.filter { job in
            let st = job.string("status").lowercased()
            let matchesTab: Bool
            switch selectedFilter {
            case "Active":
                matchesTab = !st.contains("complete") && !st.contains("cancel") && !st.contains("reject")
            case "Completed":
                matchesTab = st.contains("complete")
            case "Cancelled":
                matchesTab = st.contains("cancel") || st.contains("reject")
            default:
                matchesTab = true
            }
            if !matchesTab { return false }
            if searchText.isEmpty { return true }
            let oid = "\(job.int("id") > 0 ? job.int("id") : job.int("order_id"))"
            let client = StaffAddressBuilder.resolveCustomerName(job)
            let service = job.string("service_name")
            let fullAddr = StaffAddressBuilder.buildFullCustomerAddress(job)
            return oid.localizedCaseInsensitiveContains(searchText) ||
                client.localizedCaseInsensitiveContains(searchText) ||
                service.localizedCaseInsensitiveContains(searchText) ||
                fullAddr.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Bookings & Job Cards")
                            .font(.title2.weight(.heavy))
                            .foregroundStyle(StaffTheme.ink)
                        Text("Labeled addresses, OTP start, GPS transit & VoIP")
                            .font(.caption)
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                    Spacer()

                    Button {
                        showAddBookingSheet = true
                    } label: {
                        Label("Walk-In", systemImage: "calendar.badge.plus")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(StaffTheme.rose)
                            .clipShape(Capsule())
                    }

                    Button {
                        Task { await loadJobs() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(StaffTheme.gold)
                            .frame(width: 38, height: 38)
                            .background(StaffTheme.surface)
                            .clipShape(Circle())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)

                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(StaffTheme.textMuted)
                    TextField("Search client, order #, villa/tower, area...", text: $searchText)
                        .foregroundStyle(StaffTheme.ink)
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(StaffTheme.textMuted)
                        }
                    }
                }
                .padding(11)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(StaffTheme.border, lineWidth: 1))
                .padding(.horizontal, 16)

                HStack(spacing: 8) {
                    ForEach(filters, id: \.self) { tab in
                        let selected = selectedFilter == tab
                        Button {
                            withAnimation(.spring(response: 0.25)) {
                                selectedFilter = tab
                            }
                        } label: {
                            Text(tab)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(selected ? .white : StaffTheme.textMuted)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(selected ? StaffTheme.rose : StaffTheme.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(selected ? StaffTheme.rose : StaffTheme.border, lineWidth: 1)
                                )
                        }
                    }
                }
                .padding(.horizontal, 16)

                if isLoading && jobs.isEmpty {
                    Spacer()
                    ProgressView().tint(StaffTheme.rose)
                    Spacer()
                } else if filteredJobs.isEmpty {
                    Spacer()
                    VStack(spacing: 12) {
                        Image(systemName: "briefcase.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(StaffTheme.textMuted.opacity(0.5))
                        Text("No \(selectedFilter.lowercased()) bookings")
                            .font(.headline)
                            .foregroundStyle(StaffTheme.ink)
                        Text("Pull down to refresh or tap + Walk-In to create a direct salon/home booking.")
                            .font(.caption)
                            .foregroundStyle(StaffTheme.textMuted)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 36)
                    }
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 14) {
                            ForEach(Array(filteredJobs.enumerated()), id: \.offset) { _, job in
                                let orderId = job.int("id") > 0 ? job.int("id") : job.int("order_id")
                                jobRowCard(job, orderId: orderId)
                            }
                        }
                        .padding(16)
                        .padding(.bottom, 24)
                    }
                    .refreshable {
                        await loadJobs()
                    }
                }
            }
            .background(StaffTheme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $activeChatConversation) { conv in
                StaffChatThreadView(conversation: conv)
            }
            .sheet(isPresented: $showAddBookingSheet) {
                StaffAddBookingSheet { _ in
                    Task { await loadJobs() }
                }
            }
            .confirmationDialog(
                "Navigate to Client Address",
                isPresented: Binding(
                    get: { navPickerOrder != nil },
                    set: { if !$0 { navPickerOrder = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let targetOrder = navPickerOrder {
                    ForEach(StaffMultiMapLauncher.availableApps(for: targetOrder)) { navApp in
                        Button(navApp.rawValue) {
                            StaffMultiMapLauncher.launch(app: navApp, order: targetOrder)
                            navPickerOrder = nil
                        }
                    }
                }
                Button("Cancel", role: .cancel) { navPickerOrder = nil }
            }
            .task {
                await loadJobs()
            }
        }
    }

    private func jobRowCard(_ job: [String: Any], orderId: Int) -> some View {
        let status = job.string("status", fallback: "Assigned")
        let customerName = StaffAddressBuilder.resolveCustomerName(job)
        let rawPhone = job.string("customer_phone", fallback: job.dict("customer")?.string("phone") ?? "")
        let maskedPhone = StaffPhoneMasker.mask(rawPhone, fallbackId: orderId)
        let serviceName = job.string("service_name", fallback: job.dictArray("services").first?.string("name") ?? "Beauty Service")
        let total = job.string("total", fallback: job.string("grand_total", fallback: job.string("price", fallback: "0")))
        let fullAddress = StaffAddressBuilder.buildFullCustomerAddress(job)
        let dateSlot = "\(job.string("date", fallback: "Today")) • \(job.string("time_slot", fallback: job.string("booking_time", fallback: "Flexible")))"
        let refPhotosCount = StaffOrderReferenceMedia.referenceCount(for: job)

        return VStack(alignment: .leading, spacing: 12) {
            NavigationLink(destination: StaffJobCardView(orderId: orderId, initialJob: job)) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Text("ORDER #\(orderId)")
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(StaffTheme.gold)

                        if refPhotosCount > 0 {
                            Text("📷 \(refPhotosCount) Ref Photos")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Color.cyan)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.cyan.opacity(0.16))
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(Color.cyan.opacity(0.42), lineWidth: 0.8))
                        }

                        Spacer()
                        Text(status.uppercased())
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundStyle(status.lowercased().contains("complete") ? StaffTheme.emerald : StaffTheme.rose)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background((status.lowercased().contains("complete") ? StaffTheme.emerald : StaffTheme.rose).opacity(0.16))
                            .clipShape(Capsule())
                    }

                    Text(serviceName)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)
                        .multilineTextAlignment(.leading)

                    VStack(alignment: .leading, spacing: 6) {
                        Label("\(customerName) (\(maskedPhone))", systemImage: "person.fill")
                            .foregroundStyle(StaffTheme.ink.opacity(0.92))
                        Label(fullAddress, systemImage: "mappin.and.ellipse")
                            .lineLimit(2)
                        Label(dateSlot, systemImage: "calendar.badge.clock")
                    }
                    .font(.caption)
                    .foregroundStyle(StaffTheme.textMuted)
                }
            }
            .buttonStyle(.plain)

            Divider().background(StaffTheme.border)

            HStack(spacing: 8) {
                Text("AED \(total)")
                    .font(.subheadline.weight(.heavy))
                    .foregroundStyle(StaffTheme.emerald)

                Spacer()

                Button {
                    navPickerOrder = job
                } label: {
                    Image(systemName: "location.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)
                        .padding(8)
                        .background(StaffTheme.surfaceElevated)
                        .clipShape(Circle())
                }

                Button {
                    Task {
                        let conv = await StaffChatResolution.resolveOrderConversation(
                            orderId: orderId,
                            fallbackTitle: customerName,
                            fallbackPhone: ""
                        )
                        activeChatConversation = conv
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "bubble.left.and.bubble.right.fill")
                        Text("Chat")
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(StaffTheme.rose)
                    .clipShape(Capsule())
                }

                NavigationLink(destination: StaffJobCardView(orderId: orderId, initialJob: job)) {
                    HStack(spacing: 4) {
                        Text("Job Card")
                        Image(systemName: "arrow.right.circle.fill")
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(StaffTheme.gold)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(StaffTheme.gold.opacity(0.15))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))
    }

    private func loadJobs() async {
        isLoading = true
        defer { isLoading = false }
        let uid = auth.user?.id ?? 0
        if let res = try? await StaffAPIClient.shared.get("staff/orders", query: ["user_id": "\(uid)"]) {
            let list = res.dictArray("orders").isEmpty ? res.dictArray("data") : res.dictArray("orders")
            jobs = list
            StaffLocationTracker.shared.syncActiveOrders(list)
        }
    }
}

// MARK: - Reference Photo & LOCK-149 Customer Email OTP Helpers

enum StaffOrderReferenceMedia {
    static func extractUrls(from job: [String: Any]) -> [String] {
        var collected: [String] = []
        let candidateKeys = ["reference_images", "attachments", "style_reference_images", "client_reference_images"]
        for key in candidateKeys {
            guard let rawVal = job[key] else { continue }
            let parsed = parseMediaEntries(rawVal)
            if !parsed.isEmpty {
                collected.append(contentsOf: parsed)
                if key == "reference_images" {
                    break
                }
            }
        }
        if collected.isEmpty, let nestedOrder = job.dict("order") {
            for key in candidateKeys {
                guard let rawVal = nestedOrder[key] else { continue }
                let parsed = parseMediaEntries(rawVal)
                if !parsed.isEmpty {
                    collected.append(contentsOf: parsed)
                    if key == "reference_images" {
                        break
                    }
                }
            }
        }
        var seen = Set<String>()
        var unique: [String] = []
        for url in collected {
            let resolved = StaffMediaURL.resolve(url)
            if !resolved.isEmpty && !seen.contains(resolved) {
                seen.insert(resolved)
                unique.append(resolved)
            }
        }
        return unique
    }

    static func referenceCount(for job: [String: Any]) -> Int {
        let urlsCount = extractUrls(from: job).count
        let explicitCount = max(
            job.int("reference_images_count"),
            job.int("attachments_count", fallback: job.dict("order")?.int("reference_images_count") ?? 0)
        )
        return max(urlsCount, explicitCount)
    }

    static func normalizedJpegData(from rawData: Data) -> Data {
        if let uiImg = UIImage(data: rawData),
           let jpeg = uiImg.jpegData(compressionQuality: 0.85),
           !jpeg.isEmpty {
            return jpeg
        }
        return rawData
    }

    private static func parseMediaEntries(_ rawVal: Any) -> [String] {
        if let strList = rawVal as? [String] {
            return strList.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        if let anyList = rawVal as? [Any] {
            var out: [String] = []
            for elem in anyList {
                if let s = elem as? String {
                    let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty { out.append(clean) }
                } else if let d = elem as? [String: Any] {
                    let candidate = d.string(
                        "url",
                        fallback: d.string(
                            "image",
                            fallback: d.string(
                                "path",
                                fallback: d.string("file_url", fallback: d.string("full_url", fallback: d.string("src")))
                            )
                        )
                    )
                    if !candidate.isEmpty { out.append(candidate) }
                }
            }
            return out
        }
        if let jsonStr = rawVal as? String {
            let trimmed = jsonStr.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("["),
               let data = trimmed.data(using: .utf8),
               let decoded = try? JSONSerialization.jsonObject(with: data) {
                return parseMediaEntries(decoded)
            } else if !trimmed.isEmpty && trimmed.lowercased() != "null" {
                return [trimmed]
            }
        }
        return []
    }
}

enum StaffCustomerEmailOtpHelper {
    private static let placeholderDomains: [String] = [
        "@lipslay.com",
        "@lipslay.ae",
        "@lipslay.local"
    ]

    static func sanitizeRealEmail(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.contains("@") else { return "" }
        let lower = trimmed.lowercased()
        if lower == "null" || lower == "nil" { return "" }
        if placeholderDomains.contains(where: { lower.hasSuffix($0) }) {
            return ""
        }
        return trimmed
    }

    static func extractRealCustomerEmail(from job: [String: Any]) -> String {
        let customerDict = job.dict("customer") ?? [:]
        let candidates = [
            job.string("customer_email"),
            customerDict.string("email"),
            job.string("email")
        ]
        for c in candidates {
            let clean = sanitizeRealEmail(c)
            if !clean.isEmpty { return clean }
        }
        return ""
    }

    static func extractHistory(from job: [String: Any]) -> [[String: Any]] {
        let dictHistory = job.dictArray("email_otp_history")
        if !dictHistory.isEmpty { return dictHistory }
        if let verDict = job.dict("email_verification") {
            let nested = verDict.dictArray("history")
            if !nested.isEmpty { return nested }
        }
        if let rawArr = job["email_otp_history"] as? [Any] {
            return rawArr.compactMap { item in
                if let d = item as? [String: Any] { return d }
                if let s = item as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return ["action": s]
                }
                return nil
            }
        }
        return []
    }
}

// MARK: - Full-Screen Reference Photo Pinch-to-Zoom (`MagnificationGesture` 1x..4x) Sheet

struct StaffReferencePhotoZoomItem: Identifiable {
    let id = UUID()
    let urls: [String]
    let initialIndex: Int
}

struct StaffReferencePhotoZoomSheet: View {
    @Environment(\.dismiss) private var dismiss
    let urls: [String]
    @State private var currentIndex: Int
    @State private var currentScale: CGFloat = 1.0
    @State private var baseScale: CGFloat = 1.0
    @State private var dragOffset: CGSize = .zero
    @State private var lastDragOffset: CGSize = .zero

    init(urls: [String], initialIndex: Int) {
        self.urls = urls
        _currentIndex = State(initialValue: max(0, min(initialIndex, max(0, urls.count - 1))))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if !urls.isEmpty {
                let safeIdx = max(0, min(currentIndex, urls.count - 1))
                let activeUrl = urls[safeIdx]

                GeometryReader { geo in
                    ZStack {
                        if let validURL = URL(string: activeUrl) {
                            AsyncImage(url: validURL) { phase in
                                switch phase {
                                case .success(let image):
                                    image
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: geo.size.width, height: geo.size.height)
                                        .scaleEffect(currentScale)
                                        .offset(dragOffset)
                                case .empty:
                                    ProgressView().tint(StaffTheme.gold)
                                default:
                                    VStack(spacing: 8) {
                                        Image(systemName: "photo")
                                            .font(.largeTitle)
                                            .foregroundStyle(StaffTheme.textMuted)
                                        Text("Unable to load reference image")
                                            .font(.caption)
                                            .foregroundStyle(StaffTheme.textMuted)
                                    }
                                }
                            }
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .contentShape(Rectangle())
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                let next = baseScale * value
                                currentScale = min(4.0, max(1.0, next))
                                if currentScale <= 1.01 {
                                    dragOffset = .zero
                                    lastDragOffset = .zero
                                }
                            }
                            .onEnded { _ in
                                baseScale = currentScale
                                if currentScale <= 1.01 {
                                    withAnimation(.spring(response: 0.25)) {
                                        currentScale = 1.0
                                        baseScale = 1.0
                                        dragOffset = .zero
                                        lastDragOffset = .zero
                                    }
                                }
                            }
                    )
                    .simultaneousGesture(
                        DragGesture()
                            .onChanged { value in
                                guard currentScale > 1.02 else { return }
                                dragOffset = CGSize(
                                    width: lastDragOffset.width + value.translation.width,
                                    height: lastDragOffset.height + value.translation.height
                                )
                            }
                            .onEnded { _ in
                                lastDragOffset = dragOffset
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.spring(response: 0.28)) {
                            if currentScale > 1.2 {
                                currentScale = 1.0
                                baseScale = 1.0
                                dragOffset = .zero
                                lastDragOffset = .zero
                            } else {
                                currentScale = 2.5
                                baseScale = 2.5
                            }
                        }
                    }
                }
            }

            VStack {
                HStack {
                    Text("Reference Photo \(urls.isEmpty ? 0 : currentIndex + 1) of \(urls.count) • \(String(format: "%.1fx", currentScale))")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.black.opacity(0.6))
                        .clipShape(Capsule())

                    Spacer()

                    if currentScale > 1.05 {
                        Button {
                            withAnimation(.spring(response: 0.25)) {
                                currentScale = 1.0
                                baseScale = 1.0
                                dragOffset = .zero
                                lastDragOffset = .zero
                            }
                        } label: {
                            Text("Reset 1x")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(StaffTheme.gold)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(Color.white.opacity(0.14))
                                .clipShape(Capsule())
                        }
                    }

                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.white)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)

                Spacer()

                if urls.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(Array(urls.enumerated()), id: \.offset) { idx, thumbUrl in
                                Button {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        currentIndex = idx
                                        currentScale = 1.0
                                        baseScale = 1.0
                                        dragOffset = .zero
                                        lastDragOffset = .zero
                                    }
                                } label: {
                                    StaffAsyncImage(path: thumbUrl)
                                        .frame(width: 56, height: 56)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10)
                                                .stroke(idx == currentIndex ? StaffTheme.gold : Color.white.opacity(0.25), lineWidth: idx == currentIndex ? 2 : 1)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                    }
                    .background(Color.black.opacity(0.55))
                }
            }
        }
    }
}

// MARK: - Job Card `1..6` Client & Style Reference Photos Section

struct StaffJobReferencePhotosCard: View {
    let orderId: Int
    let job: [String: Any]
    let onReloadOrder: () async -> Void
    let onBanner: (String) -> Void
    let onError: (String) -> Void

    @State private var selectedPickerItems: [PhotosPickerItem] = []
    @State private var showReferenceCamera = false
    @State private var isUploadingRef = false
    @State private var zoomItem: StaffReferencePhotoZoomItem?

    private var referenceUrls: [String] {
        Array(StaffOrderReferenceMedia.extractUrls(from: job).prefix(6))
    }

    private var remainingSlots: Int {
        max(0, 6 - referenceUrls.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("📷 Client & Style Reference Photos (up to 6)")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(StaffTheme.ink)
                Spacer()
                Text("\(referenceUrls.count)/6")
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(referenceUrls.isEmpty ? StaffTheme.textMuted : Color.cyan)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background((referenceUrls.isEmpty ? StaffTheme.surfaceElevated : Color.cyan.opacity(0.16)))
                    .clipShape(Capsule())
            }

            if referenceUrls.isEmpty {
                Text("No reference photos attached yet. Upload client hair, nail, makeup, or bridal style inspiration photos (tap any thumbnail to pinch-zoom 1x–4x).")
                    .font(.caption)
                    .foregroundStyle(StaffTheme.textMuted)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(referenceUrls.enumerated()), id: \.offset) { idx, url in
                            Button {
                                zoomItem = StaffReferencePhotoZoomItem(urls: referenceUrls, initialIndex: idx)
                            } label: {
                                ZStack(alignment: .bottomTrailing) {
                                    StaffAsyncImage(path: url)
                                        .frame(width: 80, height: 80)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .stroke(StaffTheme.border, lineWidth: 1)
                                        )

                                    Image(systemName: "plus.magnifyingglass")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(5)
                                        .background(Color.black.opacity(0.62))
                                        .clipShape(Circle())
                                        .padding(4)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            if remainingSlots > 0 {
                HStack(spacing: 10) {
                    Button {
                        showReferenceCamera = true
                    } label: {
                        Label("Camera", systemImage: "camera.fill")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(StaffTheme.rose)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .disabled(isUploadingRef)

                    PhotosPicker(
                        selection: $selectedPickerItems,
                        maxSelectionCount: max(1, remainingSlots),
                        matching: .images
                    ) {
                        HStack(spacing: 6) {
                            if isUploadingRef {
                                ProgressView().tint(.black).scaleEffect(0.75)
                            } else {
                                Image(systemName: "photo.on.rectangle.angled")
                            }
                            Text(isUploadingRef ? "Uploading..." : "Add Photos (\(remainingSlots) left)")
                        }
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(StaffTheme.gold)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .disabled(isUploadingRef)
                    .onChange(of: selectedPickerItems) { _, items in
                        guard !items.isEmpty else { return }
                        let snapshot = Array(items.prefix(max(1, remainingSlots)))
                        selectedPickerItems = []
                        Task {
                            await uploadSelectedReferenceItems(snapshot)
                        }
                    }
                }
            } else {
                Text("✓ Maximum 6 reference photos attached to Order #\(orderId).")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(StaffTheme.emerald)
            }
        }
        .padding(16)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))
        .sheet(item: $zoomItem) { item in
            StaffReferencePhotoZoomSheet(urls: item.urls, initialIndex: item.initialIndex)
        }
        .fullScreenCover(isPresented: $showReferenceCamera) {
            StaffCameraStudioSheet(
                title: "Reference Photo Camera",
                mode: .photoOnly,
                allowViewOnceToggle: false
            ) { captured in
                Task {
                    await uploadSingleReferenceData(captured.data, index: 1)
                }
            }
        }
    }

    private func uploadSelectedReferenceItems(_ items: [PhotosPickerItem]) async {
        isUploadingRef = true
        defer { isUploadingRef = false }

        var uploadedCount = 0
        var lastErr: String?
        for (idx, item) in items.enumerated() {
            guard let rawData = try? await item.loadTransferable(type: Data.self), !rawData.isEmpty else { continue }
            let jpeg = StaffOrderReferenceMedia.normalizedJpegData(from: rawData)
            do {
                _ = try await StaffAPIClient.shared.uploadMultipart(
                    "jobs/order/\(orderId)/reference-images",
                    fields: ["order_id": "\(orderId)"],
                    fileField: "image",
                    fileName: "ref_\(orderId)_\(Int(Date().timeIntervalSince1970))_\(idx).jpg",
                    mimeType: "image/jpeg",
                    fileData: jpeg
                )
                uploadedCount += 1
            } catch {
                lastErr = (error as? StaffApiError)?.message ?? "Failed to upload reference photo."
            }
        }

        if uploadedCount > 0 {
            await onReloadOrder()
            onBanner("Uploaded \(uploadedCount) reference photo\(uploadedCount == 1 ? "" : "s") to Order #\(orderId)!")
        } else if let err = lastErr {
            onError(err)
        }
    }

    private func uploadSingleReferenceData(_ rawData: Data, index: Int) async {
        isUploadingRef = true
        defer { isUploadingRef = false }
        let jpeg = StaffOrderReferenceMedia.normalizedJpegData(from: rawData)
        do {
            _ = try await StaffAPIClient.shared.uploadMultipart(
                "jobs/order/\(orderId)/reference-images",
                fields: ["order_id": "\(orderId)"],
                fileField: "image",
                fileName: "ref_cam_\(orderId)_\(Int(Date().timeIntervalSince1970))_\(index).jpg",
                mimeType: "image/jpeg",
                fileData: jpeg
            )
            await onReloadOrder()
            onBanner("Reference photo uploaded to Order #\(orderId)!")
        } catch {
            onError((error as? StaffApiError)?.message ?? "Could not upload reference photo.")
        }
    }
}

// MARK: - LOCK-149 Job Card 1-Step Customer Email -> Auto-OTP -> `"Skip for now"` Section

struct StaffJobCustomerEmailOtpCard: View {
    let orderId: Int
    let job: [String: Any]
    let onReloadOrder: () async -> Void
    let onBanner: (String) -> Void
    let onError: (String) -> Void

    @State private var emailInput: String = ""
    @State private var otpInput: String = ""
    @State private var isSendingEmailOtp = false
    @State private var isVerifyingOtp = false
    @State private var isSkippingOtp = false
    @State private var localOtpSent = false
    @State private var localOtpVerified = false
    @State private var localOtpSkipped = false
    @State private var showHistoryExpanded = false
    @State private var inlineFeedback: String?

    private var serverCleanEmail: String {
        StaffCustomerEmailOtpHelper.extractRealCustomerEmail(from: job)
    }

    private var emailOtpSent: Bool {
        job.bool("email_otp_sent") || job.dict("email_verification")?.bool("otp_sent") == true || localOtpSent
    }

    private var emailOtpVerified: Bool {
        job.bool("email_otp_verified")
            || job.bool("customer_email_verified")
            || job.dict("email_verification")?.bool("verified") == true
            || localOtpVerified
    }

    private var emailOtpSkipped: Bool {
        job.bool("email_otp_skipped") || job.dict("email_verification")?.bool("skipped") == true || localOtpSkipped
    }

    private var emailLockedForStaff: Bool {
        job.bool("email_locked_for_staff") || job.dict("email_verification")?.bool("locked_for_staff") == true
    }

    private var emailOtpHistory: [[String: Any]] {
        StaffCustomerEmailOtpHelper.extractHistory(from: job)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Label("Customer Email & Verification OTP", systemImage: "envelope.badge.shield.half.filled")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(StaffTheme.ink)
                Spacer()
                statusBadge
            }

            if let info = inlineFeedback, !info.isEmpty {
                Text(info)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(StaffTheme.emerald)
            }

            if emailOtpVerified {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(StaffTheme.emerald)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(serverCleanEmail.isEmpty ? "Customer OTP Verified" : "Verified: \(serverCleanEmail)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        if emailLockedForStaff {
                            Text("Customer email is protected for partner privacy.")
                                .font(.caption2)
                                .foregroundStyle(StaffTheme.textMuted)
                        }
                    }
                    Spacer()
                }
                .padding(10)
                .background(StaffTheme.emerald.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                // Step 1: Customer Email Input (or Locked Email) + 1-Step Auto-Send OTP + Skip for now
                if emailLockedForStaff && !serverCleanEmail.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "lock.fill")
                            .font(.caption)
                            .foregroundStyle(StaffTheme.gold)
                        Text(serverCleanEmail)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(StaffTheme.ink)
                        Spacer()
                        Text("Locked")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(StaffTheme.gold)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(StaffTheme.gold.opacity(0.14))
                            .clipShape(Capsule())
                    }
                    .padding(10)
                    .background(StaffTheme.surfaceElevated)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                } else {
                    TextField("Customer email (e.g. client@gmail.com)", text: $emailInput)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.caption)
                        .padding(10)
                        .background(StaffTheme.surfaceElevated)
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                HStack(spacing: 8) {
                    Button {
                        Task { await saveEmailAndSendOtp() }
                    } label: {
                        HStack(spacing: 5) {
                            if isSendingEmailOtp {
                                ProgressView().tint(.black).scaleEffect(0.75)
                            } else {
                                Image(systemName: "paperplane.fill")
                            }
                            Text(emailOtpSent ? "Resend 4-Digit OTP" : "Save Email & Send OTP")
                        }
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(StaffTheme.gold)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .disabled(isSendingEmailOtp || isVerifyingOtp || isSkippingOtp)

                    if !emailOtpSent {
                        skipForNowButton
                    }
                }

                Divider().background(StaffTheme.border)

                // Step 2: 4-Digit OTP Input + Verify Button + Skip for now Button beside OTP Input
                HStack(spacing: 8) {
                    TextField("4-Digit OTP", text: $otpInput)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .font(.caption.monospacedDigit().weight(.bold))
                        .padding(10)
                        .frame(maxWidth: 120)
                        .background(StaffTheme.surfaceElevated)
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .onChange(of: otpInput) { _, val in
                            otpInput = String(val.filter(\.isNumber).prefix(4))
                        }

                    Button {
                        Task { await verifyFourDigitOtp() }
                    } label: {
                        HStack(spacing: 4) {
                            if isVerifyingOtp {
                                ProgressView().tint(.white).scaleEffect(0.75)
                            } else {
                                Image(systemName: "checkmark.shield.fill")
                            }
                            Text("Verify OTP")
                        }
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(StaffTheme.emerald)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .disabled(otpInput.count < 4 || isVerifyingOtp || isSendingEmailOtp || isSkippingOtp)

                    skipForNowButton
                }
            }

            // Expandable Audit Trail (`email_otp_history`)
            if !emailOtpHistory.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showHistoryExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.caption2)
                            Text("Email & OTP Audit Trail (\(emailOtpHistory.count))")
                                .font(.caption2.weight(.bold))
                            Spacer()
                            Image(systemName: showHistoryExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption2.weight(.bold))
                        }
                        .foregroundStyle(StaffTheme.gold)
                        .padding(.top, 2)
                    }
                    .buttonStyle(.plain)

                    if showHistoryExpanded {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(emailOtpHistory.enumerated()), id: \.offset) { _, entry in
                                let actionLabel = entry.string("action", fallback: entry.string("event", fallback: entry.string("status", fallback: "OTP Event")))
                                let emailVal = StaffCustomerEmailOtpHelper.sanitizeRealEmail(entry.string("email", fallback: entry.string("customer_email")))
                                let actorVal = entry.string("actor", fallback: entry.string("by", fallback: entry.string("staff_name")))
                                let reasonVal = entry.string("reason", fallback: entry.string("note"))
                                let timeVal = entry.string("created_at_human", fallback: entry.string("created_at", fallback: entry.string("timestamp", fallback: entry.string("at"))))

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text(actionLabel.replacingOccurrences(of: "_", with: " ").capitalized)
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(StaffTheme.ink)
                                        Spacer()
                                        if !timeVal.isEmpty {
                                            Text(timeVal)
                                                .font(.system(size: 9.5))
                                                .foregroundStyle(StaffTheme.textMuted)
                                        }
                                    }
                                    let details = [emailVal, actorVal.isEmpty ? "" : "By \(actorVal)", reasonVal]
                                        .filter { !$0.isEmpty }
                                        .joined(separator: " • ")
                                    if !details.isEmpty {
                                        Text(details)
                                            .font(.system(size: 10))
                                            .foregroundStyle(StaffTheme.textMuted)
                                    }
                                }
                                .padding(8)
                                .background(StaffTheme.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))
        .onAppear {
            syncEmailFromJob()
        }
        .onChange(of: serverCleanEmail) { _, _ in
            syncEmailFromJob()
        }
    }

    private var skipForNowButton: some View {
        Button {
            Task { await skipEmailOtpForNow() }
        } label: {
            Text(isSkippingOtp ? "..." : "Skip for now")
                .font(.caption2.weight(.bold))
                .foregroundStyle(StaffTheme.textMuted)
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(StaffTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(StaffTheme.border, lineWidth: 1))
        }
        .disabled(isSkippingOtp || isSendingEmailOtp || isVerifyingOtp)
    }

    @ViewBuilder
    private var statusBadge: some View {
        if emailOtpVerified {
            Text("VERIFIED")
                .font(.system(size: 9.5, weight: .heavy))
                .foregroundStyle(StaffTheme.emerald)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(StaffTheme.emerald.opacity(0.16))
                .clipShape(Capsule())
        } else if emailOtpSkipped {
            Text("SKIPPED FOR NOW")
                .font(.system(size: 9.5, weight: .heavy))
                .foregroundStyle(StaffTheme.amber)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(StaffTheme.amber.opacity(0.16))
                .clipShape(Capsule())
        } else if emailOtpSent {
            Text("OTP SENT")
                .font(.system(size: 9.5, weight: .heavy))
                .foregroundStyle(StaffTheme.gold)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(StaffTheme.gold.opacity(0.16))
                .clipShape(Capsule())
        } else {
            Text("OPTIONAL")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(StaffTheme.textMuted)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(StaffTheme.surfaceElevated)
                .clipShape(Capsule())
        }
    }

    private func syncEmailFromJob() {
        if !serverCleanEmail.isEmpty && (emailInput.isEmpty || emailLockedForStaff || emailOtpVerified) {
            emailInput = serverCleanEmail
        }
    }

    private func saveEmailAndSendOtp() async {
        let candidate = emailLockedForStaff && !serverCleanEmail.isEmpty ? serverCleanEmail : emailInput
        let clean = StaffCustomerEmailOtpHelper.sanitizeRealEmail(candidate)
        guard !clean.isEmpty, clean.contains(".") else {
            onError("Please enter a valid real customer email (placeholder @lipslay emails are not allowed).")
            return
        }
        isSendingEmailOtp = true
        defer { isSendingEmailOtp = false }

        do {
            _ = try await StaffAPIClient.shared.post("jobs/order/\(orderId)/verify-otp", body: [
                "action": "send_email_otp",
                "email": clean,
                "customer_email": clean
            ])
            localOtpSent = true
            localOtpSkipped = false
            inlineFeedback = "4-digit verification OTP sent to \(clean)."
            await onReloadOrder()
            onBanner("Saved customer email & sent 4-digit OTP to \(clean)!")
        } catch {
            onError((error as? StaffApiError)?.message ?? "Could not send customer email OTP. Please try again.")
        }
    }

    private func verifyFourDigitOtp() async {
        let code = String(otpInput.filter(\.isNumber).prefix(4))
        guard code.count == 4 else { return }
        isVerifyingOtp = true
        defer { isVerifyingOtp = false }

        do {
            _ = try await StaffAPIClient.shared.post("jobs/order/\(orderId)/verify-otp", body: [
                "action": "verify_otp",
                "otp": code,
                "start_otp": code
            ])
            localOtpVerified = true
            localOtpSkipped = false
            otpInput = ""
            inlineFeedback = "4-digit customer OTP verified!"
            await onReloadOrder()
            onBanner("Customer 4-digit OTP verified on Order #\(orderId)!")
        } catch {
            onError((error as? StaffApiError)?.message ?? "Invalid 4-digit OTP. Please check with the customer.")
        }
    }

    private func skipEmailOtpForNow() async {
        isSkippingOtp = true
        defer { isSkippingOtp = false }

        do {
            _ = try await StaffAPIClient.shared.post("jobs/order/\(orderId)/verify-otp", body: [
                "action": "skip_email_otp",
                "skip_email": true,
                "reason": "Skipped for now by staff"
            ])
            localOtpSkipped = true
            inlineFeedback = "Skipped customer email OTP for now."
            await onReloadOrder()
            onBanner("Customer email OTP skipped for now on Order #\(orderId).")
        } catch {
            onError((error as? StaffApiError)?.message ?? "Could not skip email OTP right now.")
        }
    }
}

// MARK: - Full Interactive Staff Job Card View (`LOCK-140` Phone Masking, `LOCK-162` Labeled Address, `LOCK-149` Email OTP, `1..6` Ref Photos, 4-Digit OTP Modal, Driver Assign & COD Receipt)

struct StaffJobCardView: View {
    @Environment(StaffAuthStore.self) private var auth
    let orderId: Int
    var initialJob: [String: Any] = [:]

    @ObservedObject private var locationTracker = StaffLocationTracker.shared

    @State private var job: [String: Any] = [:]
    @State private var currentStatus: String = "Accepted"
    @State private var isUpdating = false
    @State private var bannerMessage: String?
    @State private var errorBanner: String?

    // Hygiene Checklist & Proof Upload
    @State private var tasks: [[String: Any]] = []
    @State private var completedTaskIds: Set<Int> = []
    @State private var newTaskTitle = ""
    @State private var proofStage = "after"
    @State private var selectedProofPhoto: PhotosPickerItem?
    @State private var showProofCameraStudio = false
    @State private var isUploadingProof = false

    // Specialist Note & Multipart COD Cash Receipt Upload
    @State private var staffNoteText = ""
    @State private var isSavingNote = false
    @State private var codAmountText = ""
    @State private var codReceiptItem: PhotosPickerItem?
    @State private var codReceiptData: Data?
    @State private var showCodReceiptCamera = false
    @State private var codVerificationStatus: String = ""
    @State private var isRecordingCash = false

    // Sheets & Modals
    @State private var showNavDialog = false
    @State private var showAddOnSheet = false
    @State private var showRescheduleSheet = false
    @State private var showStartOtpSheet = false
    @State private var showAssignDriverSheet = false

    // Direct Chat Navigation
    @State private var activeChatConversation: StaffChatConversationItem?

    private let statusSteps: [(label: String, apiValue: String, icon: String)] = [
        ("Accepted", "Accepted", "checkmark.circle.fill"),
        ("On the Way (Live GPS)", "On the way", "car.fill"),
        ("Arrived at Client", "Arrived", "mappin.circle.fill"),
        ("Service Started (4-Digit OTP)", "Inprogress", "sparkles"),
        ("Completed", "Completed", "flag.checkered.circle.fill")
    ]

    private var defaultHygieneChecklist: [[String: Any]] {
        [
            ["id": 101, "title": "Sanitize hands & beauty kit tools before setup", "is_done": completedTaskIds.contains(101)],
            ["id": 102, "title": "Confirm service scope & skin/hair preferences with client", "is_done": completedTaskIds.contains(102)],
            ["id": 103, "title": "Capture Before / After quality proof photo", "is_done": completedTaskIds.contains(103)],
            ["id": 104, "title": "Clean workspace & confirm client satisfaction", "is_done": completedTaskIds.contains(104)]
        ]
    }

    private var allergyAlertText: String {
        let customer = job.dict("customer") ?? [:]
        let candidates = [
            job.string("allergies"),
            job.string("allergy_notes"),
            job.string("skin_sensitivity"),
            job.string("medical_notes"),
            customer.string("allergies"),
            customer.string("allergy_notes"),
            job.string("special_instructions")
        ]
        return candidates.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? ""
    }

    private var expectedStartOtp: String {
        job.string("start_otp", fallback: job.string("service_otp", fallback: job.string("otp_code")))
    }

    var body: some View {
        let clientName = StaffAddressBuilder.resolveCustomerName(job)
        let rawClientPhone = job.string("customer_phone", fallback: job.dict("customer")?.string("phone") ?? "")
        let maskedClientPhone = StaffPhoneMasker.mask(rawClientPhone, fallbackId: orderId)
        let clientAvatar = job.dict("customer")?.string("avatar") ?? ""
        let labeledAddressRows = StaffAddressBuilder.buildLabeledAddressRows(job)
        let pinMapUrl = StaffMultiMapLauncher.extractGoogleMapUrl(job)

        let driverDict = job.dict("driver")
        let driverId = job.int("driver_id") > 0 ? job.int("driver_id") : (driverDict?.int("id") ?? 0)
        let driverName = job.string("driver_name", fallback: driverDict?.string("name") ?? "Assigned Driver")
        let driverAvatar = driverDict?.string("avatar") ?? ""
        let driverSlot = job.string("driver_slot", fallback: driverDict?.string("shift_slot") ?? "")
        let driverStatus = job.string("driver_status", fallback: driverDict?.string("status") ?? "Coordinating")
        let isLiveTransitThisOrder = locationTracker.isTrackingActive && locationTracker.activeTransitOrderId == orderId

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let msg = bannerMessage {
                    HStack {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(.white)
                        Text(msg).font(.caption.weight(.bold)).foregroundStyle(.white)
                        Spacer()
                        Button("OK") { bannerMessage = nil }
                            .font(.caption2.weight(.heavy))
                            .foregroundStyle(.white.opacity(0.85))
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
                        Button("Dismiss") { errorBanner = nil }
                            .font(.caption2.weight(.heavy))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    .padding(12)
                    .background(StaffPalette.danger)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                // Customer Allergy / Skin Sensitivity Alert Banner
                if !allergyAlertText.isEmpty {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "cross.case.fill")
                            .font(.headline)
                            .foregroundStyle(StaffTheme.amber)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("CLIENT ALLERGY & SENSITIVITY ALERT")
                                .font(.system(size: 10, weight: .black))
                                .foregroundStyle(StaffTheme.amber)
                            Text(allergyAlertText)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(StaffTheme.ink)
                        }
                        Spacer()
                    }
                    .padding(14)
                    .background(StaffTheme.amber.opacity(0.16))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(StaffTheme.amber.opacity(0.65), lineWidth: 1.2))
                }

                if isLiveTransitThisOrder {
                    HStack(spacing: 10) {
                        Image(systemName: "location.north.line.fill")
                            .foregroundStyle(StaffTheme.emerald)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("LIVE GPS TRANSIT ACTIVE • 6s Heartbeat")
                                .font(.system(size: 10, weight: .black))
                                .foregroundStyle(StaffTheme.emerald)
                            Text("Last updated: \(locationTracker.lastSyncedAtText.isEmpty ? "Connecting..." : locationTracker.lastSyncedAtText)")
                                .font(.caption2)
                                .foregroundStyle(StaffTheme.ink)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .background(StaffTheme.emerald.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(StaffTheme.emerald.opacity(0.5), lineWidth: 1))
                }

                // 1. Order Overview & Full `LOCK-162` Multi-Line Labeled Address Card
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("ORDER #\(orderId)")
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(StaffTheme.gold)
                        Spacer()
                        Text(currentStatus.uppercased())
                            .font(.caption2.weight(.heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(StaffTheme.rose)
                            .clipShape(Capsule())
                    }

                    HStack {
                        Text(clientName)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Spacer()
                        Label(maskedClientPhone, systemImage: "lock.shield.fill")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(StaffTheme.emerald)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(StaffTheme.emerald.opacity(0.14))
                            .clipShape(Capsule())
                    }

                    // Structured `LOCK-162` Labeled Address Rows (`Flat/Villa`, `Building/Tower`, `Street`, `Landmark`, `Area/District`, `City`)
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(labeledAddressRows) { row in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: row.icon)
                                    .font(.caption)
                                    .foregroundStyle(StaffTheme.gold)
                                    .frame(width: 18)
                                Text("\(row.label):")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(StaffTheme.textMuted)
                                    .frame(width: 98, alignment: .leading)
                                Text(row.value)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(StaffTheme.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .padding(12)
                    .background(StaffTheme.surfaceElevated)
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                    if !pinMapUrl.isEmpty, let pinURL = URL(string: pinMapUrl) {
                        Link(destination: pinURL) {
                            HStack(spacing: 6) {
                                Image(systemName: "mappin.and.ellipse")
                                Text("Open Exact Customer Google Map Pin")
                                    .fontWeight(.bold)
                                Spacer()
                                Image(systemName: "arrow.up.right.square.fill")
                            }
                            .font(.caption)
                            .foregroundStyle(.black)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(StaffTheme.gold)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }

                    Label("\(job.string("date", fallback: "Today")) • \(job.string("time_slot", fallback: "Scheduled"))", systemImage: "clock.fill")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.gold)

                    HStack(spacing: 8) {
                        Button {
                            showNavDialog = true
                        } label: {
                            Label("Navigate", systemImage: "location.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(StaffTheme.emerald)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }

                        Button {
                            showRescheduleSheet = true
                        } label: {
                            Label("Reschedule", systemImage: "calendar.badge.clock")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(StaffTheme.ink)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(StaffTheme.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }

                        Button {
                            showAddOnSheet = true
                        } label: {
                            Label("Add-On", systemImage: "plus.circle.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(StaffTheme.gold)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    .padding(.top, 4)
                }
                .padding(16)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))

                // 2. Live Coordination, VoIP Call & 1-Tap Agency Driver Assignment Card
                coordinationAndDirectChatCard(
                    clientName: clientName,
                    maskedClientPhone: maskedClientPhone,
                    clientAvatar: clientAvatar,
                    driverId: driverId,
                    driverName: driverName,
                    driverAvatar: driverAvatar,
                    driverSlot: driverSlot,
                    driverStatus: driverStatus
                )

                // 2b. LOCK-149 Customer Email & Verification OTP Card (`send_email_otp` / `verify_otp` / `skip_email_otp`)
                StaffJobCustomerEmailOtpCard(
                    orderId: orderId,
                    job: job,
                    onReloadOrder: { await loadOrderDetail() },
                    onBanner: { msg in
                        errorBanner = nil
                        bannerMessage = msg
                    },
                    onError: { err in
                        errorBanner = err
                    }
                )

                // 3. Booked Services Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Booked Services")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Spacer()
                        Text("AED \(job.string("total", fallback: job.string("grand_total", fallback: job.string("price", fallback: "0"))))")
                            .font(.subheadline.weight(.heavy))
                            .foregroundStyle(StaffTheme.emerald)
                    }

                    let services = job.dictArray("services").isEmpty ? job.dictArray("order_services") : job.dictArray("services")
                    if services.isEmpty {
                        HStack {
                            Text(job.string("service_name", fallback: "Salon Home Appointment"))
                                .font(.subheadline)
                                .foregroundStyle(StaffTheme.ink)
                            Spacer()
                            Text(job.string("duration", fallback: "60 mins"))
                                .font(.caption)
                                .foregroundStyle(StaffTheme.textMuted)
                        }
                    } else {
                        ForEach(Array(services.enumerated()), id: \.offset) { _, svc in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(svc.string("name", fallback: svc.string("service_name", fallback: "Service")))
                                        .font(.subheadline)
                                        .foregroundStyle(StaffTheme.ink)
                                    let opt = svc.string("option_name", fallback: svc.string("selected_shade"))
                                    if !opt.isEmpty {
                                        Text("Option / Shade: \(opt)")
                                            .font(.caption2)
                                            .foregroundStyle(StaffTheme.gold)
                                    }
                                }
                                Spacer()
                                Text("AED \(svc.string("price", fallback: "0"))")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(StaffTheme.gold)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
                .padding(16)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))

                // 3b. `1..6` Client & Style Reference Photos Card (`POST jobs/order/{id}/reference-images` + Pinch-to-Zoom 1x..4x)
                StaffJobReferencePhotosCard(
                    orderId: orderId,
                    job: job,
                    onReloadOrder: { await loadOrderDetail() },
                    onBanner: { msg in
                        errorBanner = nil
                        bannerMessage = msg
                    },
                    onError: { err in
                        errorBanner = err
                    }
                )

                // 4. Service Hygiene Checklist & Before/After Proof Upload Card
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Label("Checklist & Before/After Proof", systemImage: "checklist.checked")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Spacer()
                        Picker("Proof", selection: $proofStage) {
                            Text("Before").tag("before")
                            Text("After").tag("after")
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 124)
                    }

                    HStack(spacing: 10) {
                        Button {
                            showProofCameraStudio = true
                        } label: {
                            Label("0.5x–3x Proof Cam", systemImage: "camera.aperture")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(StaffTheme.rose)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }

                        PhotosPicker(selection: $selectedProofPhoto, matching: .images) {
                            Label(isUploadingProof ? "Uploading..." : "Gallery (\(proofStage.capitalized))", systemImage: "photo")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(StaffTheme.gold)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .onChange(of: selectedProofPhoto) { _, item in
                            guard let item else { return }
                            Task {
                                if let data = try? await item.loadTransferable(type: Data.self) {
                                    await uploadProofPhoto(data: data)
                                }
                                selectedProofPhoto = nil
                            }
                        }
                    }

                    let activeTasks = tasks.isEmpty ? defaultHygieneChecklist : tasks
                    ForEach(Array(activeTasks.enumerated()), id: \.offset) { _, task in
                        let tid = task.int("id")
                        let done = task.bool("is_done") || task.bool("completed") || completedTaskIds.contains(tid)
                        Button {
                            Task { await toggleTaskDone(taskId: tid) }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(done ? StaffTheme.emerald : StaffTheme.textMuted)
                                Text(task.string("title", fallback: task.string("name", fallback: "Service step")))
                                    .font(.caption)
                                    .foregroundStyle(done ? StaffTheme.ink : StaffTheme.textMuted)
                                    .strikethrough(done)
                                    .multilineTextAlignment(.leading)
                                Spacer()
                            }
                            .padding(10)
                            .background(StaffTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }

                    HStack(spacing: 8) {
                        TextField("Add custom service checklist step...", text: $newTaskTitle)
                            .font(.caption)
                            .padding(10)
                            .background(StaffTheme.surfaceElevated)
                            .foregroundStyle(StaffTheme.ink)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        Button {
                            Task { await addCustomTask() }
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.title3)
                                .foregroundStyle(StaffTheme.gold)
                        }
                        .disabled(newTaskTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                .padding(16)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))

                // 5. Specialist Note & Multipart COD Receipt Upload Card
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Specialist Note & COD Receipt Settlement")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Spacer()
                        if !codVerificationStatus.isEmpty {
                            StaffStatusBadge(status: codVerificationStatus)
                        }
                    }

                    HStack(spacing: 8) {
                        TextField("Formula / client preferences note...", text: $staffNoteText)
                            .font(.caption)
                            .padding(10)
                            .background(StaffTheme.surfaceElevated)
                            .foregroundStyle(StaffTheme.ink)
                            .clipShape(RoundedRectangle(cornerRadius: 10))

                        Button {
                            Task {
                                isSavingNote = true
                                if (try? await StaffAPIClient.shared.post("jobs/notes", body: [
                                    "order_id": orderId,
                                    "note": staffNoteText,
                                    "notes": staffNoteText
                                ])) == nil {
                                    _ = try? await StaffAPIClient.shared.post("updateStaffComment", body: [
                                        "order_id": orderId,
                                        "comment": staffNoteText,
                                        "note": staffNoteText,
                                        "notes": staffNoteText
                                    ])
                                }
                                isSavingNote = false
                                bannerMessage = "Saved specialist note on Order #\(orderId)!"
                            }
                        } label: {
                            Text(isSavingNote ? "..." : "Save Note")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(StaffTheme.rose)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .disabled(staffNoteText.trimmingCharacters(in: .whitespaces).isEmpty || isSavingNote)
                    }

                    Divider().background(StaffTheme.border)

                    HStack(spacing: 8) {
                        Button {
                            showCodReceiptCamera = true
                        } label: {
                            Label(codReceiptData == nil ? "Scan Receipt" : "Receipt Attached ✓", systemImage: "camera.viewfinder")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(codReceiptData == nil ? StaffTheme.ink : StaffTheme.emerald)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(StaffTheme.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }

                        PhotosPicker(selection: $codReceiptItem, matching: .images) {
                            Label("Receipt Photo", systemImage: "doc.text.image")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(StaffTheme.gold)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(StaffTheme.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .onChange(of: codReceiptItem) { _, item in
                            guard let item else { return }
                            Task {
                                codReceiptData = try? await item.loadTransferable(type: Data.self)
                                codReceiptItem = nil
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        TextField("Cash Collected (AED)", text: $codAmountText)
                            .keyboardType(.decimalPad)
                            .font(.caption)
                            .padding(10)
                            .background(StaffTheme.surfaceElevated)
                            .foregroundStyle(StaffTheme.ink)
                            .clipShape(RoundedRectangle(cornerRadius: 10))

                        Button {
                            Task { await submitCashCollection() }
                        } label: {
                            Text(isRecordingCash ? "..." : "Record Cash")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(StaffTheme.gold)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .disabled(Double(codAmountText) == nil || isRecordingCash)
                    }
                }
                .padding(16)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))

                // 6. Status Progression Workflow Card (With 4-Digit Customer Start OTP Modal!)
                VStack(alignment: .leading, spacing: 12) {
                    Text("Update Appointment Status")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)

                    ForEach(statusSteps, id: \.label) { step in
                        let normalizedStep = step.apiValue.lowercased().replacingOccurrences(of: " ", with: "")
                        let normalizedCurrent = currentStatus.lowercased().replacingOccurrences(of: " ", with: "")
                        let isCurrent = normalizedCurrent.contains(normalizedStep)
                        Button {
                            if step.apiValue == "Inprogress" {
                                showStartOtpSheet = true
                            } else {
                                Task { await updateStatus(to: step.apiValue) }
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: step.icon)
                                    .foregroundStyle(isCurrent ? .white : StaffTheme.gold)
                                Text(step.label)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(isCurrent ? .white : StaffTheme.ink)
                                Spacer()
                                if isCurrent {
                                    Text("CURRENT")
                                        .font(.system(size: 10, weight: .heavy))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color.black.opacity(0.25))
                                        .clipShape(Capsule())
                                } else {
                                    Image(systemName: "arrow.right.circle")
                                        .foregroundStyle(StaffTheme.textMuted)
                                }
                            }
                            .padding(14)
                            .background(isCurrent ? StaffTheme.rose : StaffTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .disabled(isUpdating)
                    }
                }
                .padding(16)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))
            }
            .padding(16)
            .padding(.bottom, 28)
        }
        .background(StaffTheme.background.ignoresSafeArea())
        .navigationTitle("Job Card #\(orderId)")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $activeChatConversation) { conv in
            StaffChatThreadView(conversation: conv)
        }
        .confirmationDialog("Navigate with Maps", isPresented: $showNavDialog, titleVisibility: .visible) {
            ForEach(StaffMultiMapLauncher.availableApps(for: job)) { app in
                Button(app.rawValue) {
                    StaffMultiMapLauncher.launch(app: app, order: job)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showStartOtpSheet) {
            StaffStartJobOTPSheet(
                orderId: orderId,
                expectedOtp: expectedStartOtp,
                onVerifiedAndStarted: {
                    currentStatus = "Inprogress"
                    syncOrderTransitTracking(status: "Inprogress")
                    bannerMessage = "4-digit Start OTP verified • Order #\(orderId) is now In Progress!"
                    Task { await loadOrderDetail() }
                }
            )
        }
        .sheet(isPresented: $showAssignDriverSheet) {
            StaffAssignJobDriverSheet(
                orderId: orderId,
                currentDriverId: driverId,
                currentSlot: driverSlot
            ) { summary in
                bannerMessage = summary
                Task { await loadOrderDetail() }
            }
        }
        .sheet(isPresented: $showAddOnSheet) {
            StaffAddOnServiceSheet(orderId: orderId) {
                bannerMessage = "Add-on service added to Order #\(orderId)"
                Task { await loadOrderDetail() }
            }
        }
        .sheet(isPresented: $showRescheduleSheet) {
            let orderArea = job.string(
                "area",
                fallback: job.dict("location")?.string("area")
                    ?? job.string("area_label", fallback: job.string("city"))
            )
            StaffOrderRescheduleSheet(orderId: orderId, area: orderArea) { newSlotSummary in
                bannerMessage = "Rescheduled Order #\(orderId) to \(newSlotSummary)"
                Task { await loadOrderDetail() }
            }
        }
        .fullScreenCover(isPresented: $showProofCameraStudio) {
            StaffCameraStudioSheet(
                title: "\(proofStage.capitalized) Proof Camera",
                mode: .photoOnly,
                allowViewOnceToggle: false
            ) { captured in
                Task { await uploadProofPhoto(data: captured.data) }
            }
        }
        .fullScreenCover(isPresented: $showCodReceiptCamera) {
            StaffCameraStudioSheet(
                title: "COD Receipt Camera",
                mode: .photoOnly,
                allowViewOnceToggle: false
            ) { captured in
                codReceiptData = captured.data
            }
        }
        .task {
            job = initialJob
            currentStatus = initialJob.string("status", fallback: "Accepted")
            staffNoteText = initialJob.string("staff_note", fallback: initialJob.string("note"))
            await loadOrderDetail()
        }
    }

    private func coordinationAndDirectChatCard(
        clientName: String,
        maskedClientPhone: String,
        clientAvatar: String,
        driverId: Int,
        driverName: String,
        driverAvatar: String,
        driverSlot: String,
        driverStatus: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Encrypted Coordination & VoIP", systemImage: "lock.shield.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(StaffTheme.gold)
                Spacer()
                Button {
                    showAssignDriverSheet = true
                } label: {
                    Label(driverId > 0 ? "Change Driver" : "+ Assign Driver", systemImage: "car.badge.gearshape.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(StaffTheme.gold)
                        .clipShape(Capsule())
                }
            }

            // Client Coordination Row (Masked Phone + Pure In-App VoIP Call — Zero `tel://` Fallback!)
            HStack(spacing: 12) {
                StaffAvatarView(url: clientAvatar, name: clientName, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(clientName)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)
                    Text("\(maskedClientPhone) • Order #\(orderId)")
                        .font(.caption2)
                        .foregroundStyle(StaffTheme.textMuted)
                }
                Spacer()

                Button {
                    Task {
                        let conv = await StaffChatResolution.resolveOrderConversation(
                            orderId: orderId,
                            fallbackTitle: clientName,
                            fallbackPhone: ""
                        )
                        activeChatConversation = conv
                    }
                } label: {
                    Label("Chat", systemImage: "message.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(StaffTheme.rose)
                        .clipShape(Capsule())
                }

                Button {
                    Task {
                        let conv = await StaffChatResolution.resolveOrderConversation(
                            orderId: orderId,
                            fallbackTitle: clientName,
                            fallbackPhone: ""
                        )
                        await StaffVoipCallManager.shared.startOutgoingCall(
                            chatUuid: conv.uuid,
                            conversationId: conv.conversationId,
                            peerName: clientName,
                            peerAvatar: clientAvatar,
                            video: false
                        )
                    }
                } label: {
                    Image(systemName: "phone.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(StaffTheme.emerald)
                        .clipShape(Circle())
                }
            }
            .padding(12)
            .background(StaffTheme.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: 14))

            // Driver Coordination Row
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(Color.cyan.opacity(0.18)).frame(width: 44, height: 44)
                    Image(systemName: "car.fill").foregroundStyle(Color.cyan)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(driverId > 0 ? driverName : "Dispatch Chauffeur Fleet")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)
                    Text(driverId > 0
                         ? "Status: \(driverStatus)\(driverSlot.isEmpty ? "" : " • Slot: \(driverSlot)")"
                         : "Tap + Assign Driver or message dispatch")
                        .font(.caption2)
                        .foregroundStyle(StaffTheme.textMuted)
                }
                Spacer()

                Button {
                    Task {
                        let conv: StaffChatConversationItem
                        if driverId > 0 {
                            conv = await StaffChatResolution.resolveUserConversation(
                                userId: driverId,
                                fallbackTitle: driverName,
                                fallbackPhone: "",
                                role: "driver",
                                orderId: orderId
                            )
                        } else {
                            conv = await StaffChatResolution.resolveOrderConversation(
                                orderId: orderId,
                                fallbackTitle: "Driver Dispatch #\(orderId)",
                                fallbackPhone: ""
                            )
                        }
                        activeChatConversation = conv
                    }
                } label: {
                    Label("Chat", systemImage: "bubble.right.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.cyan)
                        .clipShape(Capsule())
                }

                Button {
                    Task {
                        let conv: StaffChatConversationItem
                        if driverId > 0 {
                            conv = await StaffChatResolution.resolveUserConversation(
                                userId: driverId,
                                fallbackTitle: driverName,
                                fallbackPhone: "",
                                role: "driver",
                                orderId: orderId
                            )
                        } else {
                            conv = await StaffChatResolution.resolveOrderConversation(
                                orderId: orderId,
                                fallbackTitle: "Driver Dispatch #\(orderId)",
                                fallbackPhone: ""
                            )
                        }
                        await StaffVoipCallManager.shared.startOutgoingCall(
                            chatUuid: conv.uuid,
                            conversationId: conv.conversationId,
                            peerName: driverId > 0 ? driverName : "Dispatch Driver",
                            peerAvatar: driverAvatar,
                            video: false
                        )
                    }
                } label: {
                    Image(systemName: "phone.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(StaffTheme.emerald)
                        .clipShape(Circle())
                }
            }
            .padding(12)
            .background(StaffTheme.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .padding(16)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))
    }

    private func loadOrderDetail() async {
        if let res = try? await StaffAPIClient.shared.get("jobs/order/\(orderId)") {
            let d = res.dict("order") ?? res.dict("data") ?? res
            if !d.isEmpty {
                job = d
                currentStatus = d.string("status", fallback: currentStatus)
                tasks = d.dictArray("tasks")
                codVerificationStatus = d.string("cash_collection_status", fallback: d.bool("cash_verified") ? "Verified" : codVerificationStatus)
                if staffNoteText.isEmpty {
                    staffNoteText = d.string("staff_note", fallback: d.string("note"))
                }
                syncOrderTransitTracking(status: currentStatus)
                return
            }
        }
        if let res = try? await StaffAPIClient.shared.get("orderDetail", query: ["order_id": "\(orderId)"]) {
            let d = res.dict("order") ?? res.dict("data") ?? res
            if !d.isEmpty {
                job = d
                currentStatus = d.string("status", fallback: currentStatus)
                syncOrderTransitTracking(status: currentStatus)
            }
        }
    }

    private func syncOrderTransitTracking(status: String) {
        let lower = status.lowercased()
        if lower.contains("way") || lower.contains("transit") || lower.contains("arrived") || lower.contains("progress") {
            locationTracker.requestPermissionsIfNeeded()
            locationTracker.startTransit(orderId: orderId)
        } else if lower.contains("complete") || lower.contains("cancel") || lower.contains("reject") {
            locationTracker.endTransit(orderId: orderId)
        }
    }

    private func submitCashCollection() async {
        guard let val = Double(codAmountText.trimmingCharacters(in: .whitespacesAndNewlines)), val > 0 else { return }
        isRecordingCash = true
        errorBanner = nil
        defer { isRecordingCash = false }

        let uid = auth.user?.id ?? StaffSessionStore.shared.userId
        do {
            if let receiptImg = codReceiptData {
                let res = try await StaffAPIClient.shared.uploadMultipart(
                    "cashCollection",
                    fields: [
                        "order_id": "\(orderId)",
                        "user_id": "\(uid)",
                        "amount": String(format: "%.2f", val),
                        "notes": "Collected on Order #\(orderId) with receipt photo"
                    ],
                    fileField: "receipt",
                    fileName: "cod_receipt_\(orderId)_\(Int(Date().timeIntervalSince1970)).jpg",
                    mimeType: "image/jpeg",
                    fileData: receiptImg
                )
                codVerificationStatus = res.string("status", fallback: "Receipt Uploaded")
            } else {
                let res = try await StaffAPIClient.shared.post("cashCollection", body: [
                    "order_id": orderId,
                    "user_id": uid,
                    "amount": val,
                    "notes": "Collected on Order #\(orderId)"
                ])
                codVerificationStatus = res.string("status", fallback: "Pending Verification")
            }
            codAmountText = ""
            codReceiptData = nil
            bannerMessage = String(format: "Recorded AED %.2f Cash Collection!", val)
        } catch {
            errorBanner = (error as? StaffApiError)?.message ?? "Could not record cash collection. Please try again."
        }
    }

    private func addCustomTask() async {
        let title = newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        errorBanner = nil
        do {
            let res = try await StaffAPIClient.shared.post("jobs/tasks", body: [
                "order_id": orderId,
                "title": title,
                "name": title
            ])
            newTaskTitle = ""
            if let newItem = res.dict("task") ?? res.dict("data"), newItem.int("id") > 0 {
                tasks.append(newItem)
            } else if res.int("id") > 0 {
                tasks.append(res)
            } else {
                await loadOrderDetail()
            }
        } catch {
            errorBanner = (error as? StaffApiError)?.message ?? "Could not add checklist task. Please try again."
        }
    }

    private func toggleTaskDone(taskId: Int) async {
        let wasCompleted = completedTaskIds.contains(taskId)
        let taskIdx = tasks.firstIndex(where: { $0.int("id") == taskId })
        let previousIsDone = taskIdx.map { tasks[$0].bool("is_done") }
        let previousCompleted = taskIdx.map { tasks[$0].bool("completed") }
        let currentlyDone = wasCompleted || (previousIsDone ?? false) || (previousCompleted ?? false)
        let nextDone = !currentlyDone

        if nextDone {
            completedTaskIds.insert(taskId)
        } else {
            completedTaskIds.remove(taskId)
        }
        if let idx = taskIdx {
            tasks[idx]["is_done"] = nextDone
            tasks[idx]["completed"] = nextDone
        }

        do {
            _ = try await StaffAPIClient.shared.post("jobs/tasks/\(taskId)/done", body: ["order_id": orderId])
        } catch {
            if wasCompleted {
                completedTaskIds.insert(taskId)
            } else {
                completedTaskIds.remove(taskId)
            }
            if let idx = taskIdx {
                tasks[idx]["is_done"] = previousIsDone ?? false
                tasks[idx]["completed"] = previousCompleted ?? false
            }
            errorBanner = (error as? StaffApiError)?.message ?? "Could not update checklist task. Please try again."
        }
    }

    private func uploadProofPhoto(data: Data) async {
        guard let targetTaskId = tasks.first(where: { $0.int("id") > 0 })?.int("id") else {
            errorBanner = "Add a checklist task first"
            return
        }
        isUploadingProof = true
        errorBanner = nil
        defer { isUploadingProof = false }
        do {
            _ = try await StaffAPIClient.shared.uploadMultipart(
                "jobs/tasks/\(targetTaskId)/proof",
                fields: ["order_id": "\(orderId)", "type": proofStage, "stage": proofStage],
                fileField: "photo",
                fileName: "proof_\(proofStage)_\(orderId).jpg",
                mimeType: "image/jpeg",
                fileData: data
            )
            completedTaskIds.insert(targetTaskId)
            bannerMessage = "\(proofStage.capitalized) quality proof photo uploaded!"
        } catch {
            errorBanner = (error as? StaffApiError)?.message ?? "Could not upload proof photo."
        }
    }

    private func updateStatus(to newStatus: String) async {
        isUpdating = true
        errorBanner = nil
        defer { isUpdating = false }
        let uid = auth.user?.id ?? StaffSessionStore.shared.userId

        var succeeded = false
        if (try? await StaffAPIClient.shared.post("orderStatusUpdate", body: [
            "order_id": orderId,
            "user_id": uid,
            "status": newStatus
        ])) != nil {
            succeeded = true
        }
        if (try? await StaffAPIClient.shared.post("staff/orders/\(orderId)/status", body: [
            "order_id": orderId,
            "user_id": uid,
            "status": newStatus
        ])) != nil {
            succeeded = true
        }

        if succeeded {
            currentStatus = newStatus
            syncOrderTransitTracking(status: newStatus)
            bannerMessage = "Order #\(orderId) updated to \(newStatus)"
        } else {
            errorBanner = "Could not update Order #\(orderId) status. Please check your connection."
        }
    }
}

// MARK: - 4-Digit Customer Start OTP Modal Sheet (`POST /orderStatusUpdate` `status: "Inprogress"` + non-fatal `/verify-otp`)

struct StaffStartJobOTPSheet: View {
    @Environment(\.dismiss) private var dismiss
    let orderId: Int
    let expectedOtp: String
    let onVerifiedAndStarted: () -> Void

    @State private var otpCode: String = ""
    @State private var isVerifying: Bool = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(systemName: "lock.rectangle.on.rectangle.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(StaffTheme.gold)
                    .padding(.top, 12)

                VStack(spacing: 6) {
                    Text("Enter 4-Digit Customer Start OTP")
                        .font(.title3.weight(.heavy))
                        .foregroundStyle(StaffTheme.ink)
                    Text("Ask the client for the 4-digit appointment Start PIN displayed on their Lipslay Customer App for Order #\(orderId).")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }

                // 4-Box Visual PIN Display + Hidden/Direct Digit Field
                ZStack {
                    HStack(spacing: 14) {
                        ForEach(0..<4, id: \.self) { idx in
                            let charStr: String = {
                                let arr = Array(otpCode)
                                return idx < arr.count ? String(arr[idx]) : "•"
                            }()
                            Text(charStr)
                                .font(.system(size: 26, weight: .black, design: .monospaced))
                                .foregroundStyle(idx < otpCode.count ? StaffTheme.gold : StaffTheme.textMuted)
                                .frame(width: 56, height: 64)
                                .background(StaffTheme.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14)
                                        .stroke(idx == otpCode.count ? StaffTheme.rose : StaffTheme.border, lineWidth: 1.5)
                                )
                        }
                    }

                    TextField("", text: $otpCode)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .foregroundStyle(.clear)
                        .tint(.clear)
                        .frame(width: 260, height: 64)
                        .onChange(of: otpCode) { _, val in
                            otpCode = String(val.filter(\.isNumber).prefix(4))
                        }
                }

                if let err = errorMessage {
                    Text(err)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(StaffPalette.danger)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }

                StaffPrimaryButton(
                    title: "Verify OTP & Start Service",
                    icon: "sparkles",
                    busy: isVerifying
                ) {
                    Task { await verifyAndStartJob() }
                }
                .disabled(otpCode.count < 4 || isVerifying)
                .padding(.horizontal, 24)

                Spacer()
            }
            .padding(.top, 10)
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationTitle("Start Order #\(orderId)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
            .interactiveDismissDisabled(isVerifying)
        }
        .presentationDetents([.medium])
    }

    private func verifyAndStartJob() async {
        let code = otpCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard code.count == 4 else {
            errorMessage = "Please enter all 4 digits of the customer's Start OTP."
            return
        }
        errorMessage = nil

        let cleanExpected = expectedOtp.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanExpected.count == 4 && cleanExpected != code {
            errorMessage = "Incorrect 4-digit Start OTP. Please double-check with the client."
            return
        }

        isVerifying = true
        defer { isVerifying = false }

        // 1. Try `/jobs/order/{id}/verify-otp` non-fatally (404 NEVER locks out starting the job!)
        do {
            _ = try await StaffAPIClient.shared.post("jobs/order/\(orderId)/verify-otp", body: [
                "action": "verify_otp",
                "order_id": orderId,
                "otp": code,
                "start_otp": code
            ])
        } catch let apiErr as StaffApiError {
            if apiErr.code == 400 || apiErr.code == 403 || apiErr.code == 422 {
                errorMessage = apiErr.message
                return
            }
            // Ignore 404 / 405 / 5xx on optional verify-otp route and proceed to `orderStatusUpdate`
        } catch {}

        // 2. Submit `status: "Inprogress"` + `"otp": code` to `POST /orderStatusUpdate`
        let uid = StaffSessionStore.shared.userId
        do {
            _ = try await StaffAPIClient.shared.post("orderStatusUpdate", body: [
                "order_id": orderId,
                "user_id": uid,
                "status": "Inprogress",
                "otp": code,
                "start_otp": code
            ])
            _ = try? await StaffAPIClient.shared.post("staff/orders/\(orderId)/status", body: [
                "order_id": orderId,
                "user_id": uid,
                "status": "In Progress",
                "otp": code
            ])
            onVerifiedAndStarted()
            dismiss()
        } catch {
            errorMessage = (error as? StaffApiError)?.message ?? "Failed to start service. Please check the OTP and try again."
        }
    }
}

// MARK: - 1-Tap Agency Driver & Shift Slot Assignment Sheet on Job Card

struct StaffAssignJobDriverSheet: View {
    @Environment(\.dismiss) private var dismiss
    let orderId: Int
    let currentDriverId: Int
    let currentSlot: String
    let onAssigned: (String) -> Void

    @State private var drivers: [[String: Any]] = []
    @State private var selectedDriverId: Int = 0
    @State private var selectedShiftSlot: String = "Morning (09:00 - 14:00)"
    @State private var isLoading = true
    @State private var isSaving = false
    @State private var errorText: String?

    private let shiftSlots = [
        "Morning (09:00 - 14:00)",
        "Afternoon (14:00 - 18:00)",
        "Evening (18:00 - 22:00)",
        "Direct Appointment Pickup/Drop"
    ]

    var body: some View {
        NavigationStack {
            Form {
                if let err = errorText {
                    Section {
                        Text(err).font(.caption).foregroundStyle(.red)
                    }
                }

                Section("Select Fleet Chauffeur / Driver") {
                    if isLoading {
                        ProgressView()
                    } else if drivers.isEmpty {
                        Text("No agency drivers linked yet. Add drivers under Me → Drivers.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(drivers.enumerated()), id: \.offset) { _, drv in
                            let did = drv.int("id") > 0 ? drv.int("id") : drv.int("user_id")
                            let name = drv.string("name", fallback: "Driver #\(did)")
                            let vehicle = drv.string("vehicle", fallback: drv.string("plate_number", fallback: "UAE Fleet"))
                            Button {
                                selectedDriverId = did
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(name).font(.subheadline.weight(.bold))
                                        Text(vehicle).font(.caption2).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if selectedDriverId == did {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(StaffTheme.emerald)
                                    }
                                }
                            }
                        }
                    }
                }

                Section("Transit Shift Slot") {
                    Picker("Shift Window", selection: $selectedShiftSlot) {
                        ForEach(shiftSlots, id: \.self) { sl in
                            Text(sl).tag(sl)
                        }
                    }
                }

                Section {
                    Button {
                        Task { await assignDriverNow() }
                    } label: {
                        HStack {
                            Spacer()
                            Text(isSaving ? "Assigning..." : "Confirm Driver & Slot Assignment")
                                .fontWeight(.bold)
                            Spacer()
                        }
                    }
                    .disabled(selectedDriverId <= 0 || isSaving)
                }
            }
            .navigationTitle("Assign Driver • #\(orderId)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                selectedDriverId = currentDriverId
                if !currentSlot.isEmpty && shiftSlots.contains(currentSlot) {
                    selectedShiftSlot = currentSlot
                }
                if let res = try? await StaffAPIClient.shared.get("staff/drivers") {
                    drivers = res.dictArray("drivers").isEmpty ? res.dictArray("data") : res.dictArray("drivers")
                    if selectedDriverId == 0, let first = drivers.first {
                        selectedDriverId = first.int("id") > 0 ? first.int("id") : first.int("user_id")
                    }
                }
                isLoading = false
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func assignDriverNow() async {
        isSaving = true
        errorText = nil
        defer { isSaving = false }

        let chosenName = drivers.first(where: {
            ($0.int("id") > 0 ? $0.int("id") : $0.int("user_id")) == selectedDriverId
        })?.string("name", fallback: "Driver") ?? "Driver"

        let payload: [String: Any] = [
            "order_id": orderId,
            "driver_id": selectedDriverId,
            "shift_slot": selectedShiftSlot,
            "driver_slot": selectedShiftSlot
        ]

        var assignedOk = false
        if (try? await StaffAPIClient.shared.post("staff/drivers/assign", body: payload)) != nil {
            assignedOk = true
        } else if (try? await StaffAPIClient.shared.post("jobs/order/\(orderId)/driver", body: payload)) != nil {
            assignedOk = true
        }

        if assignedOk {
            onAssigned("Assigned \(chosenName) (\(selectedShiftSlot)) to Order #\(orderId)")
            dismiss()
        } else {
            errorText = "Unable to assign driver right now. Please try again."
        }
    }
}

// MARK: - Reschedule Order Sheet

struct StaffOrderRescheduleSheet: View {
    @Environment(\.dismiss) private var dismiss
    let orderId: Int
    var area: String = ""
    let onRescheduled: (String) -> Void

    @State private var selectedDate = Date().addingTimeInterval(86400)
    @State private var availableSlots: [(id: Int, label: String)] = []
    @State private var selectedSlotId: Int = 0
    @State private var usingFallbackSlots = false
    @State private var isLoadingSlots = false
    @State private var slotsNotice: String?
    @State private var reason = "Client requested new appointment window"
    @State private var isSaving = false
    @State private var errorText: String?

    private let defaultSlots = ["10:00 AM -- 11:00 AM", "11:00 AM -- 12:00 PM", "12:30 PM -- 01:30 PM", "02:00 PM -- 03:00 PM", "03:30 PM -- 04:30 PM", "05:00 PM -- 06:00 PM", "06:30 PM -- 07:30 PM", "08:00 PM -- 09:00 PM"]

    var body: some View {
        NavigationStack {
            Form {
                if let err = errorText {
                    Section {
                        Text(err)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.red)
                    }
                }

                Section("Select New Date & Slot") {
                    DatePicker("New Date", selection: $selectedDate, displayedComponents: [.date])
                        .onChange(of: selectedDate) { _, _ in
                            Task { await loadSlotsForDate() }
                        }

                    if isLoadingSlots {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Loading available time slots...")
                                .font(.caption)
                                .foregroundStyle(StaffTheme.textMuted)
                        }
                    } else {
                        if let notice = slotsNotice {
                            Text(notice)
                                .font(.caption)
                                .foregroundStyle(StaffTheme.amber)
                        }
                        if !availableSlots.isEmpty {
                            Picker(usingFallbackSlots ? "Custom time" : "Time Slot", selection: $selectedSlotId) {
                                ForEach(availableSlots, id: \.id) { slot in
                                    Text(usingFallbackSlots ? "Custom time: \(slot.label)" : slot.label).tag(slot.id)
                                }
                            }
                        }
                    }
                    TextField("Reason (optional)", text: $reason)
                }

                Section {
                    Button {
                        Task {
                            guard let chosenSlot = availableSlots.first(where: { $0.id == selectedSlotId }) ?? availableSlots.first else {
                                errorText = "Please select a time slot."
                                return
                            }
                            isSaving = true
                            errorText = nil
                            let df = DateFormatter()
                            df.dateFormat = "yyyy-MM-dd"
                            let dateStr = df.string(from: selectedDate)
                            var body: [String: Any] = [
                                "order_id": orderId,
                                "date": dateStr,
                                "reason": reason
                            ]
                            if chosenSlot.id > 0 && !usingFallbackSlots {
                                body["time_slot_id"] = chosenSlot.id
                            } else {
                                body["custom_time"] = chosenSlot.label
                                body["time_slot_value"] = chosenSlot.label
                            }
                            do {
                                _ = try await StaffAPIClient.shared.post("rescheduleOrder", body: body)
                                isSaving = false
                                onRescheduled("\(dateStr) • \(chosenSlot.label)")
                                dismiss()
                            } catch {
                                isSaving = false
                                errorText = (error as? StaffApiError)?.message ?? "Unable to reschedule order right now. Please try again."
                            }
                        }
                    } label: {
                        HStack {
                            Spacer()
                            Text(isSaving ? "Rescheduling..." : "Confirm Reschedule")
                                .fontWeight(.bold)
                            Spacer()
                        }
                    }
                    .disabled(isSaving || isLoadingSlots || availableSlots.isEmpty)
                }
            }
            .navigationTitle("Reschedule #\(orderId)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                await loadSlotsForDate()
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func applyFallbackSlots(notice: String) {
        let fallback = defaultSlots.enumerated().map { (id: -($0.offset + 1), label: $0.element) }
        availableSlots = fallback
        usingFallbackSlots = true
        slotsNotice = notice
        if !fallback.contains(where: { $0.id == selectedSlotId }) {
            selectedSlotId = fallback[0].id
        }
    }

    private func loadSlotsForDate() async {
        isLoadingSlots = true
        slotsNotice = nil
        defer { isLoadingSlots = false }

        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        let dateStr = df.string(from: selectedDate)
        let query: [String: String] = [
            "area": area,
            "date": dateStr,
            "order_id": "\(orderId)",
            "staff_id": "\(StaffSessionStore.shared.userId)"
        ]

        do {
            let res = try await StaffAPIClient.shared.get("timeSlots", query: query)
            let candidates = [
                res.dictArray("slots"),
                res.dictArray("timeSlots"),
                res.dictArray("items"),
                res.dictArray("data")
            ]
            let rawSlots = candidates.first(where: { !$0.isEmpty }) ?? []
            let parsed: [(id: Int, label: String)] = rawSlots.compactMap { item in
                let slotId = item.int("id")
                var label = item.string("value")
                if label.isEmpty {
                    let start = item.string("time_start")
                    let end = item.string("time_end")
                    if !start.isEmpty && !end.isEmpty {
                        label = "\(start) -- \(end)"
                    } else {
                        label = item.string("time", fallback: item.string("slot"))
                    }
                }
                guard slotId > 0, !label.isEmpty else { return nil }
                return (id: slotId, label: label)
            }

            if !parsed.isEmpty {
                availableSlots = parsed
                usingFallbackSlots = false
                slotsNotice = nil
                if !parsed.contains(where: { $0.id == selectedSlotId }) {
                    selectedSlotId = parsed[0].id
                }
            } else {
                applyFallbackSlots(notice: "No server slots available for this date. Using Custom time fallback.")
            }
        } catch {
            let errMsg = (error as? StaffApiError)?.message
            applyFallbackSlots(notice: errMsg.map { "Could not load slots (\($0)). Using Custom time fallback." }
                               ?? "Could not load server slots. Using Custom time fallback.")
        }
    }
}

// MARK: - Add-On Service & Extra Payment Sheet

struct StaffAddOnServiceSheet: View {
    @Environment(\.dismiss) private var dismiss
    let orderId: Int
    let onAdded: () -> Void

    @State private var title = ""
    @State private var amount = ""
    @State private var notes = ""
    @State private var isSaving = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                if let err = errorText {
                    Section {
                        Text(err)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.red)
                    }
                }

                Section("Add-On Service or Extra Charge") {
                    TextField("Service Name (e.g. Gel Removal / Extra Blowdry)", text: $title)
                    TextField("Amount in AED (e.g. 75)", text: $amount)
                        .keyboardType(.decimalPad)
                    TextField("Notes for client invoice (optional)", text: $notes)
                }

                Section {
                    Button {
                        Task {
                            isSaving = true
                            errorText = nil
                            do {
                                do {
                                    _ = try await StaffAPIClient.shared.post("jobs/order/\(orderId)/addons", body: [
                                        "title": title,
                                        "name": title,
                                        "price": amount,
                                        "amount": amount,
                                        "notes": notes
                                    ])
                                } catch let err as StaffApiError where err.code == 404 || err.code == 405 {
                                    _ = try await StaffAPIClient.shared.post("jobs/order/\(orderId)/extra-payment", body: [
                                        "title": title,
                                        "amount": amount,
                                        "notes": notes
                                    ])
                                }
                                isSaving = false
                                onAdded()
                                dismiss()
                            } catch {
                                isSaving = false
                                errorText = (error as? StaffApiError)?.message ?? "Unable to add service right now. Please try again."
                            }
                        }
                    } label: {
                        HStack {
                            Spacer()
                            Text(isSaving ? "Adding..." : "Add to Order #\(orderId)")
                                .fontWeight(.bold)
                            Spacer()
                        }
                    }
                    .disabled(title.isEmpty || amount.isEmpty || isSaving)
                }
            }
            .navigationTitle("Add-On Service")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}
