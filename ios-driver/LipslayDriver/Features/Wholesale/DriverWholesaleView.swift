import SwiftUI
import UIKit
import PhotosUI

private struct DriverWholesaleDeliveryTarget: Identifiable {
    var id: String { "\(jobKind)_\(jobId)" }
    let jobId: Int
    let jobKind: String // "b2b", "shop", "commerce_order"
    let orderNumber: String
    let storeName: String
    let dropAddress: String
    let otpRequired: Bool
}

private struct DriverWholesaleNavTarget: Identifiable {
    let id = UUID()
    let address: String
    let latitude: Double?
    let longitude: Double?
    let googleMapUrl: String?
}

struct DriverWholesaleView: View {
    @EnvironmentObject private var session: DriverSessionStore
    @State private var jobs: [DriverJSON] = []
    @State private var selectedFilter: String = "All"
    @State private var isLoading = false
    @State private var updatingJobKeys: Set<String> = []
    @State private var errorMessage: String?
    @State private var showNotificationsSheet = false
    @State private var activeChat: DriverQuickChatTarget?
    @State private var openingChatKey: String?
    @State private var selectedJobDetail: DriverJSON?
    @State private var deliveryTarget: DriverWholesaleDeliveryTarget?
    @State private var navDialogTarget: DriverWholesaleNavTarget?
    @State private var inAppMapTarget: DriverMapDestination?

    private let filterTabs = ["All", "Salon Kits", "Marketplace", "B2B Wholesale"]

    private var filteredJobs: [DriverJSON] {
        jobs.filter { job in
            let kind = resolvedJobKind(job)
            switch selectedFilter {
            case "Salon Kits":
                return kind == "shop"
            case "Marketplace":
                return kind == "commerce_order"
            case "B2B Wholesale":
                return kind == "b2b"
            default:
                return true
            }
        }
    }

    private func countForFilter(_ tab: String) -> Int {
        switch tab {
        case "All":
            return jobs.count
        case "Salon Kits":
            return jobs.filter { resolvedJobKind($0) == "shop" }.count
        case "Marketplace":
            return jobs.filter { resolvedJobKind($0) == "commerce_order" }.count
        case "B2B Wholesale":
            return jobs.filter { resolvedJobKind($0) == "b2b" }.count
        default:
            return 0
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Salon Kits & Wholesale")
                                .font(.title2.bold())
                            Text("Salon Kit Transit, Marketplace Commerce & B2B Supply")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            showNotificationsSheet = true
                        } label: {
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: "bell.fill")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .frame(width: 38, height: 38)
                                    .background(Color(.secondarySystemGroupedBackground))
                                    .clipShape(Circle())

                                if session.unreadNotifications > 0 {
                                    Text("\(min(99, session.unreadNotifications))")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(DriverPalette.danger)
                                        .clipShape(Capsule())
                                        .offset(x: 4, y: -4)
                                }
                            }
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(filterTabs, id: \.self) { tab in
                                let active = selectedFilter == tab
                                let count = countForFilter(tab)
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    selectedFilter = tab
                                } label: {
                                    HStack(spacing: 5) {
                                        Text(tab)
                                            .font(.caption.weight(.bold))
                                        if count > 0 {
                                            Text("\(count)")
                                                .font(.system(size: 10, weight: .heavy))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1.5)
                                                .background(active ? Color.white.opacity(0.24) : Color(.tertiarySystemFill))
                                                .clipShape(Capsule())
                                        }
                                    }
                                    .foregroundStyle(active ? .white : .primary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(active ? DriverPalette.navBlue : Color(.secondarySystemGroupedBackground))
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(DriverTheme.surface)

                if let errorMessage {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(DriverPalette.amber)
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Spacer()
                        Button("Retry") { loadUnifiedTransitJobs() }
                            .font(.caption.bold())
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(DriverPalette.amber.opacity(0.10))
                }

                ScrollView {
                    LazyVStack(spacing: 12) {
                        if isLoading && jobs.isEmpty {
                            ProgressView("Loading Salon Kit, Marketplace & B2B transit jobs…")
                                .padding(.top, 52)
                        } else if filteredJobs.isEmpty {
                            VStack(spacing: 12) {
                                Image(systemName: "shippingbox.and.arrow.backward.fill")
                                    .font(.system(size: 46))
                                    .foregroundStyle(DriverPalette.navBlue)
                                Text("No Active Transit Deliveries")
                                    .font(.headline)
                                Text("Assigned Salon Kits, Marketplace Commerce orders, and B2B Wholesale shipments appear here.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 32)
                            }
                            .padding(.top, 64)
                        } else {
                            ForEach(driverStableRows(filteredJobs) { job in
                                let jid = job.int("id", fallback: job.int("shipment_id"))
                                let kind = resolvedJobKind(job)
                                return jid > 0 ? "\(kind)_\(jid)" : job.string("order_number", fallback: job.string("reference"))
                            }) { row in
                                transitJobCard(row.element)
                            }
                        }
                    }
                    .padding(16)
                }
                .refreshable {
                    loadUnifiedTransitJobs()
                }
            }
            .background(DriverTheme.background)
            .sheet(isPresented: $showNotificationsSheet) {
                DriverNotificationsSheetView()
                    .environmentObject(DriverSessionStore.shared)
                    .environment(DriverAuthStore.shared)
            }
            .sheet(item: $activeChat) { chat in
                NavigationStack {
                    DriverChatThreadView(
                        conversationId: chat.conversationId,
                        conversationUuid: chat.uuid,
                        peerTitle: chat.title,
                        peerPhone: chat.peerPhone,
                        peerUserId: chat.peerUserId,
                        orderId: chat.orderId,
                        shipmentId: chat.shipmentId,
                        targetRole: chat.targetRole,
                        showsCloseButton: true
                    )
                }
                .environmentObject(DriverSessionStore.shared)
                .environment(DriverAuthStore.shared)
            }
            .sheet(item: $inAppMapTarget) { dest in
                DriverMapSheetView(destination: dest)
            }
            .sheet(item: $deliveryTarget) { target in
                DriverWholesaleDeliverySheet(
                    target: target,
                    onConfirm: { otp, note, photoData in
                        advanceTransitStatus(
                            jobId: target.jobId,
                            jobKind: target.jobKind,
                            nextStatus: "delivered",
                            otp: otp,
                            note: note,
                            podPhoto: photoData
                        )
                    }
                )
            }
            .confirmationDialog(
                "Navigate to Transit Drop-Off",
                isPresented: Binding(
                    get: { navDialogTarget != nil },
                    set: { if !$0 { navDialogTarget = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let nav = navDialogTarget {
                    if let lat = nav.latitude, let lng = nav.longitude {
                        Button("In-App Route Map") {
                            inAppMapTarget = DriverMapDestination(latitude: lat, longitude: lng, label: nav.address)
                        }
                    }
                    Button("Apple Maps") {
                        DriverMultiMapLauncher.openAppleMaps(lat: nav.latitude, lng: nav.longitude, address: nav.address, googleMapUrl: nav.googleMapUrl)
                    }
                    Button("Google Maps") {
                        DriverMultiMapLauncher.openGoogleMaps(lat: nav.latitude, lng: nav.longitude, address: nav.address, googleMapUrl: nav.googleMapUrl)
                    }
                    Button("Waze Navigation") {
                        DriverMultiMapLauncher.openWaze(lat: nav.latitude, lng: nav.longitude, address: nav.address, googleMapUrl: nav.googleMapUrl)
                    }
                }
                Button("Cancel", role: .cancel) { navDialogTarget = nil }
            }
            .sheet(isPresented: Binding(
                get: { selectedJobDetail != nil },
                set: { if !$0 { selectedJobDetail = nil } }
            )) {
                if let detail = selectedJobDetail {
                    DriverWholesaleDetailSheet(
                        job: detail,
                        formattedDropAddress: parseDropAddress(detail)
                    )
                }
            }
            .onAppear {
                loadUnifiedTransitJobs()
            }
        }
    }

    // MARK: - Transit Card Renderer (`assigned -> picked -> in_transit -> delivered` + `commerce_order` Rider Fallback)
    private func transitJobCard(_ job: DriverJSON) -> some View {
        let jid = job.int("id", fallback: job.int("shipment_id"))
        let kind = resolvedJobKind(job)
        let uniqueKey = "\(kind)_\(jid)"
        let rawStatus = job.string("status", fallback: "assigned")
        let normStatus = normalizeStatus(rawStatus)
        let storeName = job.object("store")?.string("name") ?? job.string("store_name", fallback: "Lipslay Partner Hub")
        let pickupAddress = job.string("pickup_address", fallback: job.object("store")?.string("address") ?? "Lipslay UAE Dispatch Hub")
        let dropAddress = parseDropAddress(job)
        let zoneBadge = parseZoneBadge(job, dropAddress: dropAddress)
        let orderCode = job.string("order_number", fallback: job.string("reference", fallback: "#\(jid)"))
        let googleMapUrl = job.string("google_map_url", fallback: job.object("delivery_address")?.string("google_map_url") ?? "")
        let parsedMapCoords = DriverGoogleMapURLParser.extractCoordinates(from: googleMapUrl)
        let rawLat = job.double("drop_latitude", fallback: job.double("latitude", fallback: .nan))
        let rawLng = job.double("drop_longitude", fallback: job.double("longitude", fallback: .nan))
        let resolvedLat: Double? = (!rawLat.isNaN && rawLat != 0) ? rawLat : parsedMapCoords?.lat
        let resolvedLng: Double? = (!rawLng.isNaN && rawLng != 0) ? rawLng : parsedMapCoords?.lng
        let totalAmt = job.double("total_amount", fallback: job.double("delivery_fee", fallback: job.double("amount")))
        let isBusy = updatingJobKeys.contains(uniqueKey)

        let kindMeta: (label: String, icon: String, color: Color) = {
            switch kind {
            case "shop":
                return ("SALON KIT", "cross.case.fill", DriverPalette.coral)
            case "commerce_order":
                return ("MARKETPLACE", "bag.fill", DriverPalette.amber)
            default:
                return ("B2B WHOLESALE", "shippingbox.fill", DriverPalette.navBlue)
            }
        }()

        return VStack(alignment: .leading, spacing: 10) {
            // Top Row: Kind Badge, Order Code, Zone Badge & Status Pill
            HStack(spacing: 6) {
                Label(kindMeta.label, systemImage: kindMeta.icon)
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(kindMeta.color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(kindMeta.color.opacity(0.12))
                    .clipShape(Capsule())

                Text(orderCode.hasPrefix("#") ? orderCode : "#\(orderCode)")
                    .font(.subheadline.bold())

                Spacer()

                if !zoneBadge.isEmpty {
                    Text(zoneBadge)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(DriverPalette.emerald)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(DriverPalette.emerald.opacity(0.12))
                        .clipShape(Capsule())
                        .lineLimit(1)
                }

                Text(rawStatus.replacingOccurrences(of: "_", with: " ").uppercased())
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(isDeliveredStatus(normStatus) ? DriverPalette.emerald : DriverPalette.navBlue)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background((isDeliveredStatus(normStatus) ? DriverPalette.emerald : DriverPalette.navBlue).opacity(0.12))
                    .clipShape(Capsule())
            }

            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "building.2.fill")
                        .font(.caption)
                        .foregroundStyle(kindMeta.color)
                    Text(storeName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                Spacer()
                if totalAmt > 0 {
                    Text(DriverMoney.format(totalAmt, currency: job.string("currency", fallback: "AED")))
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                Label("Pickup: \(pickupAddress)", systemImage: "shippingbox.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Label("Drop-Off: \(dropAddress)", systemImage: "mappin.and.ellipse")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.tertiarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 10))

            // 4-Stage Transit Timeline (`Assigned` -> `Picked` -> `In Transit` -> `Delivered`)
            transitProgressBar(normStatus: normStatus)

            // Exact State Machine Action Button (Zero HTTP 400!)
            primaryActionForJob(
                jid: jid,
                kind: kind,
                orderCode: orderCode,
                storeName: storeName,
                dropAddress: dropAddress,
                normStatus: normStatus,
                otpRequired: job.bool("otp_required"),
                isBusy: isBusy
            )

            HStack(spacing: 8) {
                DriverSecondaryButton(title: "Navigate", icon: "location.fill", tint: DriverPalette.navBlue) {
                    navDialogTarget = DriverWholesaleNavTarget(
                        address: dropAddress,
                        latitude: resolvedLat,
                        longitude: resolvedLng,
                        googleMapUrl: googleMapUrl.isEmpty ? nil : googleMapUrl
                    )
                }

                DriverSecondaryButton(title: "Details", icon: "doc.text.magnifyingglass", tint: DriverPalette.emerald) {
                    fetchTransitDetail(jid, kind: kind, fallback: job)
                }

                DriverSecondaryButton(
                    title: "Dispatch Chat",
                    icon: "bubble.left.fill",
                    tint: DriverPalette.coral,
                    isLoading: openingChatKey == uniqueKey,
                    disabled: openingChatKey != nil
                ) {
                    openShipmentChat(jobKey: uniqueKey, shipmentId: jid, storeName: storeName)
                }
            }
        }
        .padding(15)
        .background(DriverTheme.surface)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(DriverTheme.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private func transitProgressBar(normStatus: String) -> some View {
        let stages = ["Assigned", "Picked", "In Transit", "Delivered"]
        let idx: Int = {
            if isDeliveredStatus(normStatus) { return 3 }
            if ["in_transit", "out_for_delivery", "on_the_way", "en_route"].contains(normStatus) { return 2 }
            if ["picked", "picked_up", "ready", "ready_for_pickup"].contains(normStatus) { return 1 }
            return 0
        }()

        HStack(spacing: 4) {
            ForEach(0..<stages.count, id: \.self) { step in
                let activeColor: Color = step < idx ? DriverPalette.emerald : (step == idx ? DriverPalette.coral : Color.secondary.opacity(0.35))
                VStack(spacing: 3) {
                    Capsule()
                        .fill(activeColor)
                        .frame(height: 4)
                    Text(stages[step])
                        .font(.system(size: 9.5, weight: step == idx ? .bold : .medium))
                        .foregroundStyle(activeColor)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func primaryActionForJob(
        jid: Int,
        kind: String,
        orderCode: String,
        storeName: String,
        dropAddress: String,
        normStatus: String,
        otpRequired: Bool,
        isBusy: Bool
    ) -> some View {
        if isDeliveredStatus(normStatus) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(DriverPalette.emerald)
                Text("Transit Delivered & Confirmed")
                    .font(.caption.bold())
                    .foregroundStyle(DriverPalette.emerald)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(DriverPalette.emerald.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        } else if kind == "commerce_order" {
            // Rider CommerceOrder state machine: `accepted/preparing/ready/ready_for_pickup -> out_for_delivery -> delivered`
            if ["out_for_delivery", "in_transit", "on_the_way", "en_route"].contains(normStatus) {
                DriverPrimaryButton(
                    title: "Mark Delivered",
                    icon: "checkmark.circle.fill",
                    isLoading: isBusy
                ) {
                    deliveryTarget = DriverWholesaleDeliveryTarget(
                        jobId: jid,
                        jobKind: kind,
                        orderNumber: orderCode,
                        storeName: storeName,
                        dropAddress: dropAddress,
                        otpRequired: otpRequired
                    )
                }
            } else {
                DriverPrimaryButton(
                    title: "Start Out for Delivery",
                    icon: "box.truck.fill",
                    isLoading: isBusy,
                    useNavy: true
                ) {
                    advanceTransitStatus(jobId: jid, jobKind: kind, nextStatus: "out_for_delivery", otp: "", note: "", podPhoto: nil)
                }
            }
        } else {
            // Exact B2bOps & ShopDelivery state machine: `assigned -> picked -> in_transit -> delivered`
            if ["in_transit", "on_the_way", "en_route", "out_for_delivery"].contains(normStatus) {
                DriverPrimaryButton(
                    title: "Mark Delivered",
                    icon: "checkmark.circle.fill",
                    isLoading: isBusy
                ) {
                    deliveryTarget = DriverWholesaleDeliveryTarget(
                        jobId: jid,
                        jobKind: kind,
                        orderNumber: orderCode,
                        storeName: storeName,
                        dropAddress: dropAddress,
                        otpRequired: otpRequired
                    )
                }
            } else if ["picked", "picked_up"].contains(normStatus) {
                DriverPrimaryButton(
                    title: "Start In Transit",
                    icon: "arrow.right.circle.fill",
                    isLoading: isBusy,
                    useNavy: true
                ) {
                    advanceTransitStatus(jobId: jid, jobKind: kind, nextStatus: "in_transit", otp: "", note: "", podPhoto: nil)
                }
            } else {
                DriverPrimaryButton(
                    title: "Mark Picked",
                    icon: "shippingbox.and.arrow.backward.fill",
                    isLoading: isBusy,
                    useNavy: true
                ) {
                    advanceTransitStatus(jobId: jid, jobKind: kind, nextStatus: "picked", otp: "", note: "", podPhoto: nil)
                }
            }
        }
    }

    // MARK: - Helpers & Address / Zone Parsers
    private func resolvedJobKind(_ job: DriverJSON) -> String {
        let explicit = job.string("_job_kind")
        if !explicit.isEmpty { return explicit }
        if job.string("source").lowercased() == "commerce_order" {
            return "commerce_order"
        }
        let jt = job.string("job_type").lowercased()
        if jt.contains("shop") { return "shop" }
        return "b2b"
    }

    private func parseDropAddress(_ job: DriverJSON) -> String {
        if let addrObj = job.object("delivery_address") ?? job.object("drop_location") {
            let built = DriverBookingStore.buildDeduplicatedAddress(
                flatVilla: addrObj.string("flat_villa", fallback: addrObj.string("apartment")),
                building: addrObj.string("building", fallback: addrObj.string("building_name")),
                street: addrObj.string("street"),
                landmark: addrObj.string("landmark"),
                area: addrObj.string("area", fallback: addrObj.string("district")),
                emirate: addrObj.string("emirate", fallback: addrObj.string("city")),
                rawAddress: addrObj.string("address", fallback: addrObj.string("formatted_address"))
            )
            if !built.isEmpty { return built }
        }
        let rawDelivery = job.string("delivery_address")
        if rawDelivery.hasPrefix("{"),
           let data = rawDelivery.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let addrObj = DriverJSON(dict)
            let built = DriverBookingStore.buildDeduplicatedAddress(
                flatVilla: addrObj.string("flat_villa", fallback: addrObj.string("apartment")),
                building: addrObj.string("building", fallback: addrObj.string("building_name")),
                street: addrObj.string("street"),
                landmark: addrObj.string("landmark"),
                area: addrObj.string("area"),
                emirate: addrObj.string("emirate", fallback: addrObj.string("city")),
                rawAddress: addrObj.string("address", fallback: addrObj.string("formatted_address"))
            )
            if !built.isEmpty { return built }
        }
        if !rawDelivery.isEmpty { return rawDelivery }
        let drop = job.string("drop_address", fallback: job.string("shipping_address", fallback: job.string("address")))
        return drop.isEmpty ? "UAE Salon / Client Drop-Off" : drop
    }

    private func parseZoneBadge(_ job: DriverJSON, dropAddress: String) -> String {
        for key in ["zone_name", "zone", "emirate", "area", "city"] {
            let val = job.string(key)
            if !val.isEmpty { return val }
        }
        if let addrObj = job.object("delivery_address") {
            let area = addrObj.string("area", fallback: addrObj.string("city", fallback: addrObj.string("emirate")))
            if !area.isEmpty { return area }
        }
        let knownZones = [
            "Dubai Marina", "Business Bay", "Downtown Dubai", "Jumeirah", "Palm Jumeirah",
            "Al Barsha", "Al Quoz", "JLT", "Deira", "Dubai", "Abu Dhabi", "Sharjah",
            "Ajman", "Ras Al Khaimah", "Fujairah", "Umm Al Quwain"
        ]
        for z in knownZones where dropAddress.localizedCaseInsensitiveContains(z) {
            return z
        }
        return "UAE Zone"
    }

    private func normalizeStatus(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "-", with: "_")
    }

    private func isDeliveredStatus(_ norm: String) -> Bool {
        ["delivered", "complete", "completed", "dropped"].contains(norm)
    }

    // MARK: - Network Fetch (`GET /driver/b2b/jobs` + `GET /driver/shop/jobs`)
    private func loadUnifiedTransitJobs() {
        isLoading = true
        errorMessage = nil

        Task {
            var merged: [DriverJSON] = []
            var anySuccess = false
            var lastCaughtError: Error?

            do {
                let shopRes = try await DriverApiClient.shared.get("/driver/shop/jobs")
                anySuccess = true
                let shopArr = shopRes.array("jobs").isEmpty ? shopRes.array("data") : shopRes.array("jobs")
                for item in shopArr {
                    var raw = item.raw
                    let src = item.string("source").lowercased()
                    raw["_job_kind"] = (src == "commerce_order") ? "commerce_order" : "shop"
                    merged.append(DriverJSON(raw))
                }
            } catch {
                lastCaughtError = error
            }

            do {
                let b2bRes = try await DriverApiClient.shared.get("/driver/b2b/jobs")
                anySuccess = true
                let b2bArr = b2bRes.array("jobs").isEmpty ? b2bRes.array("data") : b2bRes.array("jobs")
                for item in b2bArr {
                    var raw = item.raw
                    raw["_job_kind"] = "b2b"
                    merged.append(DriverJSON(raw))
                }
            } catch {
                lastCaughtError = error
            }

            await MainActor.run {
                if anySuccess {
                    self.jobs = merged
                    self.errorMessage = nil
                } else if let lastCaughtError {
                    self.errorMessage = lastCaughtError.localizedDescription
                }
                self.isLoading = false
            }
        }
    }

    // MARK: - Status Transition Engine (`assigned -> picked -> in_transit -> delivered` + Commerce Fallback)
    private func advanceTransitStatus(
        jobId: Int,
        jobKind: String,
        nextStatus: String,
        otp: String,
        note: String,
        podPhoto: Data?
    ) {
        guard jobId > 0 else { return }
        let uniqueKey = "\(jobKind)_\(jobId)"
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        errorMessage = nil
        let previousJobs = jobs

        jobs = jobs.map { item in
            let currentId = item.int("id", fallback: item.int("shipment_id"))
            let currentKind = resolvedJobKind(item)
            guard currentId == jobId && currentKind == jobKind else { return item }
            var dict = item.raw
            dict["status"] = nextStatus
            return DriverJSON(dict)
        }

        updatingJobKeys.insert(uniqueKey)

        Task {
            do {
                if jobKind == "commerce_order" {
                    try await advanceCommerceOrder(jobId: jobId, nextStatus: nextStatus, otp: otp, note: note, podPhoto: podPhoto)
                } else {
                    let endpoint = (jobKind == "shop")
                        ? "/driver/shop/jobs/\(jobId)/status"
                        : "/driver/b2b/jobs/\(jobId)/status"
                    try await advanceB2bOrShopJob(endpoint: endpoint, jobId: jobId, nextStatus: nextStatus, otp: otp, note: note, podPhoto: podPhoto)
                }

                await MainActor.run {
                    self.updatingJobKeys.remove(uniqueKey)
                    loadUnifiedTransitJobs()
                }
            } catch {
                await MainActor.run {
                    self.jobs = previousJobs
                    self.updatingJobKeys.remove(uniqueKey)
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func advanceB2bOrShopJob(
        endpoint: String,
        jobId: Int,
        nextStatus: String,
        otp: String,
        note: String,
        podPhoto: Data?
    ) async throws {
        var body: [String: Any] = ["status": nextStatus]
        if !otp.isEmpty { body["otp"] = otp }
        if !note.isEmpty {
            body["pod_note"] = note
            body["note"] = note
        }
        if let podPhoto {
            body["photo_base64"] = podPhoto.base64EncodedString()
        }

        let res = try await DriverApiClient.shared.post(endpoint, body: body)
        let isValid = res.raw["errors"] == nil && res.raw["error"] == nil
            && (res.raw["status"] as? Bool != false) && (res.raw["ok"] as? Bool != false)
        if !isValid {
            let msg = res.string("message", fallback: res.string("error", fallback: "Unable to update transit status."))
            throw DriverApiError.message(msg, 400)
        }
    }

    private func advanceCommerceOrder(
        jobId: Int,
        nextStatus: String,
        otp: String,
        note: String,
        podPhoto: Data?
    ) async throws {
        let mappedStatus: String = {
            let norm = normalizeStatus(nextStatus)
            if ["delivered", "completed", "complete"].contains(norm) { return "delivered" }
            if ["picked", "picked_up", "in_transit", "out_for_delivery"].contains(norm) { return "out_for_delivery" }
            return "ready_for_pickup"
        }()

        var payload: [String: Any] = ["status": mappedStatus]
        if !otp.isEmpty { payload["otp"] = otp }
        if !note.isEmpty {
            payload["pod_note"] = note
            payload["note"] = note
        }
        if let podPhoto {
            payload["photo_base64"] = podPhoto.base64EncodedString()
        }

        let candidateEndpoints = [
            "/driver/b2b/jobs/\(jobId)/status",
            "/driver/shop/jobs/\(jobId)/status"
        ]
        var lastError: Error?
        for ep in candidateEndpoints {
            do {
                let res = try await DriverApiClient.shared.post(ep, body: payload)
                let ok = res.raw["errors"] == nil && res.raw["error"] == nil && (res.raw["ok"] as? Bool != false)
                if ok { return }
            } catch {
                lastError = error
            }
        }
        if mappedStatus == "delivered" {
            payload["status"] = "completed"
            for ep in candidateEndpoints {
                if let res = try? await DriverApiClient.shared.post(ep, body: payload),
                   (res.raw["ok"] as? Bool != false) {
                    return
                }
            }
        }
        throw lastError ?? DriverApiError.message("Unable to update marketplace order status.", 400)
    }

    private func fetchTransitDetail(_ id: Int, kind: String, fallback: DriverJSON) {
        Task {
            let endpoint: String? = {
                switch kind {
                case "shop": return "/driver/shop/jobs/\(id)"
                case "b2b": return "/driver/b2b/jobs/\(id)"
                default: return nil
                }
            }()
            if let endpoint, let res = try? await DriverApiClient.shared.get(endpoint) {
                await MainActor.run {
                    var obj = (res.object("job") ?? res).raw
                    obj["_job_kind"] = kind
                    self.selectedJobDetail = DriverJSON(obj)
                }
            } else {
                await MainActor.run {
                    self.selectedJobDetail = fallback
                }
            }
        }
    }

    private func openShipmentChat(jobKey: String, shipmentId: Int, storeName: String) {
        guard openingChatKey == nil else { return }
        openingChatKey = jobKey
        Task {
            let conv = await DriverChatResolution.resolveWholesaleShipmentConversation(
                shipmentId: shipmentId,
                fallbackTitle: "Dispatch · \(storeName)"
            )
            await MainActor.run {
                self.openingChatKey = nil
                self.activeChat = DriverQuickChatTarget(
                    conversationId: conv.conversationId,
                    uuid: conv.uuid,
                    title: conv.title,
                    peerPhone: conv.peerPhone,
                    peerUserId: conv.peerUserId,
                    shipmentId: shipmentId,
                    targetRole: "dispatch"
                )
            }
        }
    }
}

private struct DriverWholesaleDeliverySheet: View {
    let target: DriverWholesaleDeliveryTarget
    let onConfirm: (String, String, Data?) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var otpCode: String = ""
    @State private var deliveryNote: String = ""
    @State private var photoData: Data?
    @State private var pickerItem: PhotosPickerItem?
    @State private var showCameraStudio = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Drop-Off Verification (\(target.orderNumber))") {
                    LabeledContent("Partner / Store", value: target.storeName)
                    LabeledContent("Destination", value: target.dropAddress)
                    TextField(target.otpRequired ? "Recipient OTP Code (Required)" : "Recipient OTP Code (Optional)", text: $otpCode)
                        .keyboardType(.numberPad)
                    TextField("POD / receiver note (optional)", text: $deliveryNote)
                }

                Section("Proof Photo (POD)") {
                    Button {
                        showCameraStudio = true
                    } label: {
                        Label("Capture via 0.5x–3x Camera Studio", systemImage: "camera.aperture")
                            .font(.subheadline.bold())
                            .foregroundStyle(DriverPalette.coral)
                    }

                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Label(photoData == nil ? "Pick Photo from Library" : "Change Selected Photo", systemImage: "photo.on.rectangle")
                    }
                    .onChange(of: pickerItem) { _, newItem in
                        guard let newItem else { return }
                        Task {
                            if let data = try? await newItem.loadTransferable(type: Data.self) {
                                let compressed: Data
                                if let img = UIImage(data: data), let jpg = DriverImageCompressor.compressJPEG(img) {
                                    compressed = jpg
                                } else {
                                    compressed = data
                                }
                                await MainActor.run {
                                    self.photoData = compressed
                                    self.pickerItem = nil
                                }
                            } else {
                                await MainActor.run {
                                    self.pickerItem = nil
                                }
                            }
                        }
                    }

                    if let photoData, let uiImage = UIImage(data: photoData) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFill()
                            .frame(height: 170)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }

                Section {
                    DriverPrimaryButton(
                        title: "Confirm Delivered",
                        icon: "checkmark.seal.fill",
                        disabled: target.otpRequired && otpCode.trimmingCharacters(in: .whitespaces).isEmpty
                    ) {
                        let cleanOtp = otpCode.trimmingCharacters(in: .whitespacesAndNewlines)
                        let cleanNote = deliveryNote.trimmingCharacters(in: .whitespacesAndNewlines)
                        onConfirm(cleanOtp, cleanNote, photoData)
                        dismiss()
                    }
                }
            }
            .navigationTitle("Complete Transit Delivery")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .fullScreenCover(isPresented: $showCameraStudio) {
                DriverCameraStudioSheet(
                    title: "Transit POD \(target.orderNumber)",
                    mode: .photoOnly
                ) { media in
                    if case .photo(let data) = media {
                        self.photoData = data
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct DriverWholesaleDetailSheet: View {
    let job: DriverJSON
    let formattedDropAddress: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let jid = job.int("id", fallback: job.int("shipment_id"))
        let code = job.string("order_number", fallback: "#\(jid)")
        NavigationStack {
            List {
                Section("Transit Overview") {
                    LabeledContent("Reference", value: code)
                    LabeledContent("Status", value: job.string("status", fallback: "assigned").replacingOccurrences(of: "_", with: " ").capitalized)
                    LabeledContent("Store / Hub", value: job.object("store")?.string("name") ?? job.string("store_name", fallback: "Lipslay Store"))
                    let fee = job.double("total_amount", fallback: job.double("delivery_fee", fallback: job.double("amount")))
                    if fee > 0 {
                        LabeledContent("Amount / Fee", value: DriverMoney.format(fee, currency: job.string("currency", fallback: "AED")))
                    }
                }

                Section("Locations") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Pickup")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                        Text(job.string("pickup_address", fallback: job.object("store")?.string("address") ?? "Warehouse"))
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Drop-Off")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                        Text(formattedDropAddress)
                    }
                }

                let items = job.array("items")
                if !items.isEmpty {
                    Section("Manifest Items (\(items.count))") {
                        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                            HStack {
                                Text(item.string("name", fallback: item.string("product_name", fallback: "Supply Item")))
                                    .font(.subheadline)
                                Spacer()
                                Text("x\(max(1, item.int("quantity", fallback: item.int("qty", fallback: 1))))")
                                    .font(.caption.bold())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Transit \(code)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
