import SwiftUI
import MapKit
import PhotosUI
import UIKit

/// Booking Detail, 4-Digit `startOtp`, Live 10s + Soketi Provider Map Tracking (`provider.lat`/`lng` + ETA + `driver_status` + Apple/Google Maps),
/// `"📷 Booking Reference Photos"` with Full-Screen Pinch-to-Zoom + `"+ Add Photo"` (`POST /customer-orders/{id}/reference-images`),
/// Cancel Confirmation Dialog, 1-Tap Rebook, and Multipart Photo Review Sheet.
struct BookingDetailView: View {
    let booking: Booking

    struct ZoomPhotoTarget: Identifiable {
        let id = UUID()
        let url: String
    }

    @ObservedObject private var draft = BookingDraftStore.shared
    @State private var liveTrackingPayload: LipslayJSON?
    @State private var liveStatus: String = ""
    @State private var liveDate: String = ""
    @State private var liveTime: String = ""
    @State private var referenceImageUrls: [String] = []
    @State private var addReferencePickerItems: [PhotosPickerItem] = []
    @State private var isUploadingReferencePhoto = false
    @State private var activeZoomPhoto: ZoomPhotoTarget?
    @State private var showCancelConfirm = false
    @State private var showRescheduleSheet = false
    @State private var showRebookWizard = false
    @State private var showReviewSheet = false
    @State private var activeTaxInvoiceSource: CustomerTaxInvoiceSource?
    @State private var rating: Int = 5
    @State private var reviewText: String = ""
    @State private var reviewPhotoItem: PhotosPickerItem?
    @State private var reviewPhotoData: Data?
    @State private var isSubmittingReview = false
    @State private var reviewError: String?
    @State private var statusMessage: String?
    @State private var openedConversation: LipslayJSON?
    @State private var navigateToChat = false
    @Environment(\.dismiss) private var dismiss

    private let api = AppEnvironment.shared.api
    private let stages = ["Pending", "Accepted", "On the Way", "Arrived", "In Progress", "Completed"]

    private var effectiveStatus: String {
        !liveStatus.isEmpty ? liveStatus : booking.status
    }

    private var effectiveDate: String {
        !liveDate.isEmpty ? liveDate : booking.date
    }

    private var effectiveTime: String {
        !liveTime.isEmpty ? liveTime : booking.time
    }

    private var isActiveBooking: Bool {
        let s = effectiveStatus.lowercased()
        return !s.contains("complete") && !s.contains("cancel") && !s.contains("reject")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                LipslayBackBar(title: booking.code.isEmpty ? "Order #\(booking.id)" : "Order #\(booking.code)")

                // Summary Header Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(booking.service.isEmpty ? "Home Service Booking" : booking.service)
                            .font(.headlineSmall)
                            .foregroundColor(LipslayPalette.ink)
                        Spacer()
                        StatusPill(status: effectiveStatus)
                    }
                    HStack(spacing: 14) {
                        Label(effectiveDate, systemImage: "calendar")
                        if !effectiveTime.isEmpty {
                            Label(effectiveTime, systemImage: "clock")
                        }
                    }
                    .font(.bodySmall)
                    .foregroundColor(LipslayPalette.mute)

                    if !booking.area.isEmpty {
                        Label("\(booking.area)\(booking.city.isEmpty ? "" : ", \(booking.city)")", systemImage: "mappin.and.ellipse")
                            .font(.bodySmall)
                            .foregroundColor(LipslayPalette.mute)
                    }

                    if booking.price > 0 {
                        Text("Total: \(booking.currency) \(Money.format(booking.price))")
                            .font(.titleMedium)
                            .foregroundColor(LipslayPalette.coral)
                    }
                }
                .padding(16)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .padding(.horizontal, 20)

                // 4-Digit Doorstep Start OTP Card
                if isActiveBooking && !effectiveStartOtp.isEmpty {
                    HStack(spacing: 14) {
                        Image(systemName: "key.fill")
                            .font(.title2)
                            .foregroundColor(LipslayPalette.emerald)
                            .frame(width: 44, height: 44)
                            .background(LipslayPalette.emerald.opacity(0.14))
                            .clipShape(Circle())

                        VStack(alignment: .leading, spacing: 3) {
                            Text("DOORSTEP START OTP")
                                .font(.system(size: 10, weight: .heavy))
                                .foregroundColor(LipslayPalette.emerald)
                            Text("Share this 4-digit PIN when your specialist arrives")
                                .font(.caption)
                                .foregroundColor(LipslayPalette.mute)
                        }
                        Spacer()
                        Text(effectiveStartOtp)
                            .font(.system(size: 22, weight: .heavy, design: .monospaced))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(LipslayPalette.emerald)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                    }
                    .padding(16)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .padding(.horizontal, 20)
                }

                // 📷 Booking Reference Photos Card (Pinch-to-Zoom + "+ Add Photo" while active)
                if !referenceImageUrls.isEmpty || isActiveBooking {
                    bookingReferencePhotosCard
                }

                // Live Timeline Card
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Live Service Timeline")
                            .font(.titleMedium)
                            .foregroundColor(LipslayPalette.ink)
                        Spacer()
                        if let eta = effectiveEtaMinutes, eta > 0 && isActiveBooking {
                            Text("ETA ~\(eta) min")
                                .font(.caption.weight(.bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(LipslayPalette.navBlue)
                                .clipShape(Capsule())
                        }
                    }

                    if !effectiveDriverStatus.isEmpty {
                        Label("Dispatch: \(effectiveDriverStatus)", systemImage: "car.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(LipslayPalette.coral)
                    }

                    ForEach(Array(stages.enumerated()), id: \.offset) { idx, stage in
                        let reached = idx <= currentStageIndex
                        HStack(spacing: 12) {
                            Circle()
                                .fill(reached ? LipslayPalette.emerald : LipslayPalette.subtle.opacity(0.35))
                                .frame(width: 22, height: 22)
                                .overlay(
                                    Image(systemName: reached ? "checkmark" : "circle.fill")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundColor(.white)
                                )
                            Text(stage)
                                .font(reached ? .titleSmall : .bodyMedium)
                                .foregroundColor(reached ? LipslayPalette.ink : LipslayPalette.mute)
                            Spacer()
                        }
                    }
                }
                .padding(16)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .padding(.horizontal, 20)

                // Live Provider / Driver Location Map Card + Apple/Google Maps
                if let lat = providerLat, let lng = providerLng, abs(lat) > 1, abs(lng) > 1 {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("Live Specialist / Driver Radar", systemImage: "location.fill")
                                .font(.titleSmall)
                                .foregroundColor(LipslayPalette.ink)
                            Spacer()
                            Button("Refresh") {
                                Task { await loadProviderLocation() }
                            }
                            .font(.labelMedium)
                            .foregroundColor(LipslayPalette.navBlue)
                        }

                        Map(initialPosition: .region(MKCoordinateRegion(
                            center: CLLocationCoordinate2D(latitude: lat, longitude: lng),
                            span: MKCoordinateSpan(latitudeDelta: 0.018, longitudeDelta: 0.018)
                        ))) {
                            Marker(booking.expertName ?? "Specialist", coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lng))
                                .tint(LipslayPalette.coral)
                        }
                        .frame(height: 195)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))

                        HStack(spacing: 10) {
                            Button {
                                if let u = URL(string: "https://maps.apple.com/?daddr=\(lat),\(lng)&dirflg=d") {
                                    UIApplication.shared.open(u)
                                }
                            } label: {
                                Label("Apple Maps", systemImage: "map.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(LipslayPalette.ink)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background(LipslayPalette.pageBg)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)

                            Button {
                                let gUrl = URL(string: "comgooglemaps://?daddr=\(lat),\(lng)&directionsmode=driving")
                                let webUrl = URL(string: "https://www.google.com/maps/dir/?api=1&destination=\(lat),\(lng)")
                                if let gUrl, UIApplication.shared.canOpenURL(gUrl) {
                                    UIApplication.shared.open(gUrl)
                                } else if let webUrl {
                                    UIApplication.shared.open(webUrl)
                                }
                            } label: {
                                Label("Google Maps", systemImage: "location.north.line.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(LipslayPalette.navBlue)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background(LipslayPalette.pageBg)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(16)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .padding(.horizontal, 20)
                }

                // Actions: Chat, Tax Invoice / PDF, Rebook, Rate & Review, Cancel with Confirmation
                VStack(spacing: 10) {
                    LipslayPrimaryButton(title: "Chat with Specialist", icon: "bubble.left.and.bubble.right.fill") {
                        Task { await openOrderChat() }
                    }

                    Button {
                        if booking.id > 0 {
                            activeTaxInvoiceSource = .serviceBooking(orderId: "\(booking.id)")
                        } else if !booking.code.isEmpty {
                            activeTaxInvoiceSource = .serviceBooking(orderId: booking.code)
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "doc.text.fill")
                                .font(.system(size: 15, weight: .semibold))
                            Text("Tax Invoice / PDF")
                                .font(.system(size: 14, weight: .bold))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .foregroundColor(LipslayPalette.ink)
                        .background(LipslayPalette.luxeGoldChampagne.opacity(0.22))
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                .stroke(LipslayPalette.luxeGold, lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    LipslayOutlineButton(title: "1-Tap Rebook Appointment") {
                        rebookIntoCart()
                    }

                    if isActiveBooking {
                        HStack(spacing: 10) {
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                showRescheduleSheet = true
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "calendar.badge.clock")
                                        .font(.system(size: 14, weight: .semibold))
                                    Text("Reschedule")
                                        .font(.titleSmall)
                                }
                                .foregroundColor(LipslayPalette.navBlue)
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                                .background(LipslayPalette.navBlue.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                            }
                            .buttonStyle(.plain)

                            Button {
                                showCancelConfirm = true
                            } label: {
                                Text("Cancel Booking")
                                    .font(.titleSmall)
                                    .foregroundColor(LipslayPalette.danger)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 46)
                                    .background(LipslayPalette.danger.opacity(0.1))
                                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    LipslayOutlineButton(title: "Contact Lipslay Support") {
                        Task { await openSupportChat() }
                    }

                    if effectiveStatus.lowercased().contains("complete") {
                        LipslayPrimaryButton(title: "Write a 5-Star Review", icon: "star.fill") {
                            showReviewSheet = true
                        }
                    }

                    if let msg = statusMessage {
                        Text(msg).font(.bodySmall).foregroundColor(LipslayPalette.emerald)
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.bottom, 24)
        }
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .navigationBarHidden(true)
        .confirmationDialog(
            "Cancel this booking?",
            isPresented: $showCancelConfirm,
            titleVisibility: .visible
        ) {
            Button("Yes, Cancel Booking", role: .destructive) {
                Task { await cancelBooking() }
            }
            Button("Keep Appointment", role: .cancel) {}
        } message: {
            Text("If you paid via Wallet or Card, any eligible refund will be credited back automatically per Lipslay policy.")
        }
        .onChange(of: addReferencePickerItems) { _, picked in
            guard !picked.isEmpty else { return }
            Task { await uploadAdditionalReferencePhotos(picked) }
        }
        .onReceive(RealtimeChatClient.shared.orderTrackingSubject) { env in
            if env.channel.hasSuffix(".\(booking.id)") {
                liveTrackingPayload = env.payload
                let st = env.payload.string("status")
                if !st.isEmpty { liveStatus = st }
                mergeReferenceImages(from: env.payload)
            }
        }
        .task {
            if referenceImageUrls.isEmpty && !booking.referenceImages.isEmpty {
                referenceImageUrls = booking.referenceImages
            }
            if booking.id > 0 {
                RealtimeChatClient.shared.subscribeOrderTracking(orderId: booking.id)
                await hydrateOrderDetailsAndReferences()
            }
            await loadProviderLocation()
            // 10-second foreground-only live tracking loop while booking is active
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                if Task.isCancelled || !isActiveBooking { break }
                if ApiClient.isAppInForeground {
                    await loadProviderLocation()
                }
            }
        }
        .onDisappear {
            if booking.id > 0 {
                RealtimeChatClient.shared.unsubscribeOrderTracking(orderId: booking.id)
            }
        }
        .sheet(isPresented: $showReviewSheet) { reviewSheet }
        .sheet(isPresented: $showRescheduleSheet) {
            BookingRescheduleSheet(booking: booking) { newDate, newTime, msg in
                liveDate = newDate
                liveTime = newTime
                statusMessage = msg
                Task { await AppEnvironment.shared.bookings.load() }
            }
        }
        .sheet(isPresented: $showRebookWizard) { BookingWizardView() }
        .sheet(item: $activeTaxInvoiceSource) { src in
            InAppTaxInvoiceSheet(source: src)
        }
        .fullScreenCover(item: $activeZoomPhoto) { target in
            BookingReferencePhotoZoomSheet(imageUrl: target.url)
        }
        .navigationDestination(isPresented: $navigateToChat) {
            if let conv = openedConversation {
                ChatThreadView(conversation: conv)
            }
        }
    }

    // MARK: - 📷 Booking Reference Photos Card

    private var bookingReferencePhotosCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("📷 Booking Reference Photos")
                    .font(.titleMedium)
                    .foregroundColor(LipslayPalette.ink)
                Spacer()
                if isUploadingReferencePhoto {
                    ProgressView().scaleEffect(0.8)
                } else if isActiveBooking && referenceImageUrls.count < 6 {
                    PhotosPicker(
                        selection: $addReferencePickerItems,
                        maxSelectionCount: max(1, 6 - referenceImageUrls.count),
                        matching: .images
                    ) {
                        Text("+ Add Photo")
                            .font(.labelMedium)
                            .foregroundColor(.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(LipslayPalette.coral)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            if referenceImageUrls.isEmpty {
                Text("Attach up to 6 style, nail shade, or room reference photos for your specialist.")
                    .font(.caption)
                    .foregroundColor(LipslayPalette.mute)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(referenceImageUrls, id: \.self) { rawUrl in
                            Button {
                                activeZoomPhoto = ZoomPhotoTarget(url: rawUrl)
                            } label: {
                                LipslayAsyncImage(path: rawUrl)
                                    .frame(width: 82, height: 82)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .stroke(LipslayPalette.border, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Text("Tap any photo to open full-screen pinch-to-zoom.")
                    .font(.caption2)
                    .foregroundColor(LipslayPalette.mute)
            }
        }
        .padding(16)
        .background(LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .padding(.horizontal, 20)
    }

    @MainActor
    private func hydrateOrderDetailsAndReferences() async {
        guard booking.id > 0 else { return }
        if let res = try? await api.get("/customer-orders/\(booking.id)") {
            mergeReferenceImages(from: res)
        }
    }

    private func mergeReferenceImages(from json: LipslayJSON) {
        let extracted = Booking.extractReferenceImagePaths(from: json)
        guard !extracted.isEmpty else { return }
        var combined = referenceImageUrls
        for item in extracted where !combined.contains(item) {
            combined.append(item)
        }
        referenceImageUrls = combined
    }

    @MainActor
    private func uploadAdditionalReferencePhotos(_ picked: [PhotosPickerItem]) async {
        addReferencePickerItems = []
        guard booking.id > 0 else { return }
        let slotsLeft = max(0, 6 - referenceImageUrls.count)
        guard slotsLeft > 0 else { return }

        isUploadingReferencePhoto = true
        defer { isUploadingReferencePhoto = false }

        for (idx, item) in picked.prefix(slotsLeft).enumerated() {
            guard let rawData = try? await item.loadTransferable(type: Data.self) else { continue }
            let jpeg = UIImage(data: rawData)?.jpegData(compressionQuality: 0.82) ?? rawData
            do {
                let res = try await api.postMultipart(
                    "/customer-orders/\(booking.id)/reference-images",
                    fileData: jpeg,
                    filename: "order_\(booking.id)_ref_\(idx).jpg",
                    fieldName: "image",
                    mimeType: "image/jpeg"
                )
                mergeReferenceImages(from: res)
                let d = res.json("data").object != nil ? res.json("data") : res
                let single = [d.string("url"), d.string("path"), d.string("image_url"), res.string("url"), res.string("path")]
                    .first(where: { !$0.isEmpty }) ?? ""
                if !single.isEmpty && !referenceImageUrls.contains(single) {
                    referenceImageUrls.append(single)
                }
                statusMessage = "Reference photo added to booking!"
            } catch {
                statusMessage = (error as? ApiError)?.message ?? error.localizedDescription
            }
        }
        await AppEnvironment.shared.bookings.load()
    }

    private var currentStageIndex: Int {
        let s = effectiveStatus.lowercased()
        if s.contains("complete") { return 5 }
        if s.contains("progress") || s.contains("started") { return 4 }
        if s.contains("arriv") { return 3 }
        if s.contains("way") || s.contains("en_route") || s.contains("dispatched") { return 2 }
        if s.contains("accept") || s.contains("confirm") { return 1 }
        return 0
    }

    private var effectiveStartOtp: String {
        let liveOtp = liveTrackingPayload?.string("start_otp", default: liveTrackingPayload?.string("otp_code") ?? "") ?? ""
        return !liveOtp.isEmpty ? liveOtp : booking.startOtp
    }

    private var effectiveEtaMinutes: Int? {
        if let liveEta = liveTrackingPayload?.int("eta_minutes"), liveEta > 0 {
            return liveEta
        }
        if let pEta = liveTrackingPayload?.json("provider").int("eta_minutes"), pEta > 0 {
            return pEta
        }
        return booking.etaMinutes
    }

    private var effectiveDriverStatus: String {
        let liveDrv = liveTrackingPayload?.string("driver_status", default: liveTrackingPayload?.json("driver").string("status") ?? "") ?? ""
        return !liveDrv.isEmpty ? liveDrv : booking.driverStatus
    }

    private var providerLat: Double? {
        guard let p = liveTrackingPayload else { return booking.latitude }
        return p.json("provider").value("lat").double
            ?? p.json("provider").value("latitude").double
            ?? p.json("driver").value("lat").double
            ?? p.json("driver").value("latitude").double
            ?? p.value("latitude").double
            ?? p.value("lat").double
            ?? booking.latitude
    }

    private var providerLng: Double? {
        guard let p = liveTrackingPayload else { return booking.longitude }
        return p.json("provider").value("lng").double
            ?? p.json("provider").value("longitude").double
            ?? p.json("driver").value("lng").double
            ?? p.json("driver").value("longitude").double
            ?? p.value("longitude").double
            ?? p.value("lng").double
            ?? booking.longitude
    }

    // MARK: - 5-Star Review Sheet with Multipart Photo Upload

    private var reviewSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Text("Rate Your Experience")
                        .font(.headlineSmall)
                        .foregroundColor(LipslayPalette.ink)

                    HStack(spacing: 12) {
                        ForEach(1...5, id: \.self) { star in
                            Button {
                                rating = star
                            } label: {
                                Image(systemName: star <= rating ? "star.fill" : "star")
                                    .font(.system(size: 32))
                                    .foregroundColor(LipslayPalette.starGold)
                            }
                        }
                    }

                    TextField("Share your feedback about the specialist…", text: $reviewText, axis: .vertical)
                        .lineLimit(3...6)
                        .padding(14)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm))

                    PhotosPicker(selection: $reviewPhotoItem, matching: .images) {
                        HStack(spacing: 8) {
                            Image(systemName: reviewPhotoData == nil ? "camera.fill" : "checkmark.circle.fill")
                                .foregroundColor(reviewPhotoData == nil ? LipslayPalette.coral : LipslayPalette.emerald)
                            Text(reviewPhotoData == nil ? "Add Look / Result Photo (Optional)" : "Review Photo Attached ✓")
                                .font(.bodySmall.weight(.semibold))
                                .foregroundColor(LipslayPalette.ink)
                            Spacer()
                        }
                        .padding(14)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                    }
                    .onChange(of: reviewPhotoItem) { _, item in
                        guard let item else { return }
                        Task {
                            if let data = try? await item.loadTransferable(type: Data.self) {
                                reviewPhotoData = data
                            }
                        }
                    }

                    if let reviewError, !reviewError.isEmpty {
                        Text(reviewError)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(LipslayPalette.danger)
                            .multilineTextAlignment(.center)
                    }

                    LipslayPrimaryButton(
                        title: "Submit Review",
                        icon: "paperplane.fill",
                        busy: isSubmittingReview
                    ) {
                        Task { await submitReview() }
                    }
                }
                .padding(20)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Write Review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { showReviewSheet = false }
                }
            }
        }
    }

    private func submitReview() async {
        isSubmittingReview = true
        reviewError = nil
        defer { isSubmittingReview = false }
        do {
            if let photoData = reviewPhotoData {
                _ = try await api.postMultipart(
                    "/review",
                    fileData: photoData,
                    filename: "review_\(booking.id).jpg",
                    fieldName: "photo",
                    mimeType: "image/jpeg",
                    extras: [
                        "order_id": "\(booking.id)",
                        "rating": "\(rating)",
                        "content": reviewText,
                        "comment": reviewText
                    ]
                )
            } else {
                _ = try await api.post("/review", [
                    "order_id": booking.id,
                    "rating": rating,
                    "content": reviewText,
                    "comment": reviewText
                ])
            }
            statusMessage = "Thank you! Your verified review has been submitted."
            showReviewSheet = false
        } catch {
            reviewError = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    private func rebookIntoCart() {
        draft.clear()
        if !booking.rawItems.isEmpty {
            for item in booking.rawItems {
                draft.add(
                    service: item,
                    expertId: booking.expertId > 0 ? booking.expertId : nil,
                    expertName: booking.expertName
                )
            }
        } else if booking.serviceId > 0 {
            draft.add(
                service: LipslayJSON([
                    "id": booking.serviceId,
                    "name": booking.service,
                    "price": max(0, booking.price - draft.transportFee)
                ]),
                expertId: booking.expertId > 0 ? booking.expertId : nil,
                expertName: booking.expertName
            )
        }
        if draft.items.isEmpty {
            statusMessage = "Select services from the catalog to rebook."
        } else {
            showRebookWizard = true
        }
    }

    private func loadProviderLocation() async {
        guard booking.id > 0 else { return }
        if let trk = try? await api.get("/customer-orders/\(booking.id)/live-tracking") {
            let root = trk.json("data").raw != nil ? trk.json("data") : trk
            liveTrackingPayload = root
            let st = root.string("status", default: trk.string("status"))
            if !st.isEmpty { liveStatus = st }
            mergeReferenceImages(from: root)
        } else if let loc = try? await api.get("/booking/\(booking.id)/provider-location") {
            liveTrackingPayload = loc
            let st = loc.string("status")
            if !st.isEmpty { liveStatus = st }
            mergeReferenceImages(from: loc)
        }
    }

    private func openOrderChat() async {
        if let res = try? await api.post("/messenger/open-order", ["order_id": booking.id]) {
            openedConversation = res.json("conversation").raw != nil ? res.json("conversation") : res
            navigateToChat = true
        } else {
            let title = booking.expertName ?? "Order #\(booking.code.isEmpty ? "\(booking.id)" : booking.code)"
            openedConversation = LipslayJSON([
                "id": booking.id,
                "uuid": "\(booking.id)",
                "name": title,
                "title": title,
                "booking_id": booking.id
            ])
            navigateToChat = true
        }
    }

    private func openSupportChat() async {
        if let res = try? await api.post("/messenger/open-support", ["order_id": booking.id]) {
            openedConversation = res.json("conversation").raw != nil ? res.json("conversation") : res
            navigateToChat = true
        } else {
            openedConversation = LipslayJSON([
                "id": booking.id,
                "uuid": "support_\(booking.id)",
                "name": "Lipslay Official Agency",
                "title": "Lipslay Official Agency"
            ])
            navigateToChat = true
        }
    }

    private func cancelBooking() async {
        do {
            _ = try await api.post("/order/cancel", ["order_id": booking.id, "orderId": booking.id])
            liveStatus = "Cancelled"
            statusMessage = "Booking cancelled."
            await AppEnvironment.shared.bookings.load()
        } catch {
            statusMessage = (error as? ApiError)?.message ?? "Unable to cancel booking."
        }
    }
}

// MARK: - Full-Screen Pinch-to-Zoom Reference Photo Sheet

struct BookingReferencePhotoZoomSheet: View {
    let imageUrl: String
    @Environment(\.dismiss) private var dismiss
    @State private var currentScale: CGFloat = 1.0
    @State private var gestureScale: CGFloat = 1.0
    @State private var currentOffset: CGSize = .zero
    @State private var gestureOffset: CGSize = .zero

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            LipslayAsyncImage(path: imageUrl, contentMode: .fit, placeholder: .black)
                .scaleEffect(max(1.0, min(5.0, currentScale * gestureScale)))
                .offset(
                    x: currentOffset.width + gestureOffset.width,
                    y: currentOffset.height + gestureOffset.height
                )
                .gesture(
                    MagnificationGesture()
                        .onChanged { val in
                            gestureScale = val
                        }
                        .onEnded { val in
                            currentScale = max(1.0, min(5.0, currentScale * val))
                            gestureScale = 1.0
                            if currentScale <= 1.01 {
                                currentOffset = .zero
                            }
                        }
                )
                .simultaneousGesture(
                    DragGesture()
                        .onChanged { val in
                            guard currentScale > 1.01 else { return }
                            gestureOffset = val.translation
                        }
                        .onEnded { val in
                            guard currentScale > 1.01 else { return }
                            currentOffset = CGSize(
                                width: currentOffset.width + val.translation.width,
                                height: currentOffset.height + val.translation.height
                            )
                            gestureOffset = .zero
                        }
                )
                .onTapGesture(count: 2) {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                        if currentScale > 1.1 {
                            currentScale = 1.0
                            currentOffset = .zero
                        } else {
                            currentScale = 2.5
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 30))
                    .foregroundColor(.white.opacity(0.9))
                    .padding(20)
            }
        }
    }
}

// MARK: - Booking Reschedule Sheet (`POST /customer-orders/{orderId}/reschedule`)

struct BookingRescheduleSheet: View {
    let booking: Booking
    let onRescheduled: (_ newDate: String, _ newTime: String, _ message: String) -> Void

    struct RescheduleSlot: Identifiable, Hashable {
        let localId: String
        let timeSlotId: Int?
        let label: String
        let isCustom: Bool
        var id: String { localId }
    }

    @Environment(\.dismiss) private var dismiss
    @State private var selectedDate: Date = {
        let today = Calendar.current.startOfDay(for: Date())
        return Calendar.current.date(byAdding: .day, value: 1, to: today) ?? Date()
    }()
    @State private var slots: [RescheduleSlot] = []
    @State private var selectedSlot: RescheduleSlot?
    @State private var isLoadingSlots = false
    @State private var isUsingCustomSlots = false
    @State private var slotsNotice: String?
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    private let api = AppEnvironment.shared.api

    private static let customTimeSlots: [String] = [
        "10:00 AM - 11:00 AM",
        "11:00 AM - 12:00 PM",
        "12:00 PM - 01:00 PM",
        "01:00 PM - 02:00 PM",
        "02:00 PM - 03:00 PM",
        "03:00 PM - 04:00 PM",
        "04:00 PM - 05:00 PM",
        "05:00 PM - 06:00 PM",
        "06:00 PM - 07:00 PM",
        "07:00 PM - 08:00 PM",
        "08:00 PM - 09:00 PM"
    ]

    private static let ymdFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private var minSelectableDate: Date {
        Calendar.current.startOfDay(for: Date())
    }

    private var formattedSelectedDate: String {
        Self.ymdFormatter.string(from: selectedDate)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(booking.service.isEmpty ? "Reschedule Booking" : booking.service)
                            .font(.titleMedium)
                            .foregroundColor(LipslayPalette.ink)
                        Text("Current: \(booking.date)\(booking.time.isEmpty ? "" : " • \(booking.time)")")
                            .font(.caption)
                            .foregroundColor(LipslayPalette.mute)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Select New Date")
                            .font(.titleSmall)
                            .foregroundColor(LipslayPalette.ink)
                        DatePicker(
                            "Date",
                            selection: $selectedDate,
                            in: minSelectableDate...,
                            displayedComponents: .date
                        )
                        .datePickerStyle(.graphical)
                        .tint(LipslayPalette.coral)
                        .padding(8)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(isUsingCustomSlots ? "Custom Time Slots" : "Available Time Slots")
                                .font(.titleSmall)
                                .foregroundColor(LipslayPalette.ink)
                            Spacer()
                            if isLoadingSlots {
                                ProgressView().scaleEffect(0.8)
                            }
                        }

                        if isUsingCustomSlots {
                            Text("Showing custom time windows (no live specialist slots available for this date).")
                                .font(.caption)
                                .foregroundColor(LipslayPalette.mute)
                        }

                        if let notice = slotsNotice, !notice.isEmpty {
                            Text(notice)
                                .font(.caption)
                                .foregroundColor(LipslayPalette.amber)
                        }

                        if !isLoadingSlots && slots.isEmpty {
                            Text("No time slots found for \(formattedSelectedDate).")
                                .font(.caption)
                                .foregroundColor(LipslayPalette.mute)
                        } else {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                                ForEach(slots) { slot in
                                    let isSelected = selectedSlot?.id == slot.id
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        selectedSlot = slot
                                    } label: {
                                        Text(slot.label)
                                            .font(.caption.weight(.bold))
                                            .foregroundColor(isSelected ? .white : LipslayPalette.ink)
                                            .multilineTextAlignment(.center)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 12)
                                            .padding(.horizontal, 8)
                                            .background(isSelected ? LipslayPalette.coral : LipslayPalette.surface2)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                                    .stroke(isSelected ? LipslayPalette.coral : LipslayPalette.border, lineWidth: 1)
                                            )
                                            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    if let err = errorMessage, !err.isEmpty {
                        Text(err)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(LipslayPalette.danger)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(LipslayPalette.danger.opacity(0.1))
                            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    }

                    LipslayPrimaryButton(
                        title: "Confirm Reschedule",
                        icon: "calendar.badge.clock",
                        enabled: selectedSlot != nil && !isLoadingSlots,
                        busy: isSubmitting
                    ) {
                        Task { await submitReschedule() }
                    }
                }
                .padding(20)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Reschedule Booking")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                await loadSlots()
            }
            .onChange(of: selectedDate) { _, _ in
                Task { await loadSlots() }
            }
        }
    }

    @MainActor
    private func loadSlots() async {
        slotsNotice = nil
        errorMessage = nil

        guard booking.expertId > 0 else {
            applyCustomSlots()
            return
        }

        isLoadingSlots = true
        defer { isLoadingSlots = false }

        let dateStr = formattedSelectedDate
        do {
            let res = try await api.get("/v1/mobile/booking/slots?expert_id=\(booking.expertId)&date=\(dateStr)")
            let parsed = Self.parseSlots(from: res)
            if parsed.isEmpty {
                applyCustomSlots()
            } else {
                isUsingCustomSlots = false
                slots = parsed
                if let current = selectedSlot, let match = parsed.first(where: { $0.label == current.label }) {
                    selectedSlot = match
                } else {
                    selectedSlot = parsed.first
                }
            }
        } catch {
            slotsNotice = (error as? ApiError)?.message ?? "Could not load live slots; showing custom time windows."
            applyCustomSlots()
        }
    }

    private func applyCustomSlots() {
        isUsingCustomSlots = true
        let custom = Self.customTimeSlots.enumerated().map { idx, label in
            RescheduleSlot(localId: "custom_\(idx)", timeSlotId: nil, label: label, isCustom: true)
        }
        slots = custom
        selectedSlot = custom.first
    }

    private static func parseSlots(from obj: LipslayJSON) -> [RescheduleSlot] {
        var parsed: [RescheduleSlot] = []
        var seenLabels: Set<String> = []
        let dataObj = obj.json("data")
        let candidateArrays = [
            obj.jsonArray("slots"),
            obj.jsonArray("available_slots"),
            dataObj.jsonArray("slots"),
            dataObj.jsonArray("available_slots")
        ]
        for arr in candidateArrays {
            for (idx, s) in arr.enumerated() {
                if s.value("available").raw != nil && !s.bool("available", default: true) {
                    continue
                }
                if let rawStr = s.string, !rawStr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let clean = rawStr.trimmingCharacters(in: .whitespacesAndNewlines)
                    if seenLabels.insert(clean).inserted {
                        parsed.append(RescheduleSlot(localId: "str_\(idx)_\(clean)", timeSlotId: nil, label: clean, isCustom: false))
                    }
                    continue
                }
                let startEnd = "\(s.string("time_start")) - \(s.string("time_end"))"
                    .trimmingCharacters(in: CharacterSet(charactersIn: " -"))
                let label = [
                    s.string("label"),
                    s.string("display"),
                    s.string("time_slot_value"),
                    s.string("time"),
                    startEnd
                ].first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? ""
                let clean = label.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty, seenLabels.insert(clean).inserted else { continue }
                let sid = s.int("id") != 0 ? s.int("id") : s.int("time_slot_id")
                parsed.append(
                    RescheduleSlot(
                        localId: "slot_\(sid)_\(idx)_\(clean)",
                        timeSlotId: sid > 0 ? sid : nil,
                        label: clean,
                        isCustom: false
                    )
                )
            }
        }
        return parsed
    }

    @MainActor
    private func submitReschedule() async {
        guard let slot = selectedSlot else { return }
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }

        let dateStr = formattedSelectedDate
        var payload: [String: Any] = [
            "date": dateStr,
            "time_slot": slot.label
        ]
        if let sid = slot.timeSlotId, sid > 0 {
            payload["time_slot_id"] = sid
        }

        do {
            let res = try await api.post("/customer-orders/\(booking.id)/reschedule", payload)
            if res.value("ok").raw != nil && !res.bool("ok", default: true) {
                errorMessage = res.string("message", default: "Unable to reschedule this booking.")
                return
            }
            let updatedDate = res.string("date").isEmpty ? dateStr : res.string("date")
            let updatedTime = [
                res.string("time_slot_value"),
                res.string("time_slot"),
                slot.label
            ].first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? slot.label
            let message = res.string("message", default: "Booking rescheduled to \(updatedDate) (\(updatedTime)).")
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onRescheduled(updatedDate, updatedTime, message)
            dismiss()
        } catch {
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }
}
