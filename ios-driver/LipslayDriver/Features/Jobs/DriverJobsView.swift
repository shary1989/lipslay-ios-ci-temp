import SwiftUI
import UIKit
import MapKit
import PhotosUI
import AudioToolbox

// MARK: - Multi-Map Navigation Helper (Apple Maps, Google Maps, Waze + `google_map_url` Support)
enum DriverMultiMapLauncher {
    private static func resolveCoords(lat: Double?, lng: Double?, googleMapUrl: String?) -> (Double, Double)? {
        if let lat, let lng, !lat.isNaN, !lng.isNaN, (lat != 0 || lng != 0) {
            return (lat, lng)
        }
        if let parsed = DriverGoogleMapURLParser.extractCoordinates(from: googleMapUrl) {
            return (parsed.lat, parsed.lng)
        }
        return nil
    }

    static func openAppleMaps(lat: Double?, lng: Double?, address: String, googleMapUrl: String? = nil) {
        if let (rlat, rlng) = resolveCoords(lat: lat, lng: lng, googleMapUrl: googleMapUrl) {
            if let url = URL(string: "https://maps.apple.com/?daddr=\(rlat),\(rlng)&dirflg=d") {
                UIApplication.shared.open(url)
                return
            }
        }
        let encoded = address.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        if let url = URL(string: "https://maps.apple.com/?daddr=\(encoded)&dirflg=d") {
            UIApplication.shared.open(url)
        }
    }

    static func openGoogleMaps(lat: Double?, lng: Double?, address: String, googleMapUrl: String? = nil) {
        if let (rlat, rlng) = resolveCoords(lat: lat, lng: lng, googleMapUrl: googleMapUrl) {
            if let appUrl = URL(string: "comgooglemaps://?daddr=\(rlat),\(rlng)&directionsmode=driving"),
               UIApplication.shared.canOpenURL(appUrl) {
                UIApplication.shared.open(appUrl)
                return
            }
            if let webUrl = URL(string: "https://www.google.com/maps/dir/?api=1&destination=\(rlat),\(rlng)") {
                UIApplication.shared.open(webUrl)
                return
            }
        }
        if let rawMap = googleMapUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawMap.isEmpty,
           let directUrl = URL(string: rawMap) {
            UIApplication.shared.open(directUrl)
            return
        }
        let encoded = address.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        if let appUrl = URL(string: "comgooglemaps://?daddr=\(encoded)&directionsmode=driving"),
           UIApplication.shared.canOpenURL(appUrl) {
            UIApplication.shared.open(appUrl)
            return
        }
        if let webUrl = URL(string: "https://www.google.com/maps/dir/?api=1&destination=\(encoded)") {
            UIApplication.shared.open(webUrl)
        }
    }

    static func openWaze(lat: Double?, lng: Double?, address: String, googleMapUrl: String? = nil) {
        if let (rlat, rlng) = resolveCoords(lat: lat, lng: lng, googleMapUrl: googleMapUrl) {
            if let appUrl = URL(string: "waze://?ll=\(rlat),\(rlng)&navigate=yes"),
               UIApplication.shared.canOpenURL(appUrl) {
                UIApplication.shared.open(appUrl)
                return
            }
            if let webUrl = URL(string: "https://waze.com/ul?ll=\(rlat),\(rlng)&navigate=yes") {
                UIApplication.shared.open(webUrl)
                return
            }
        }
        let encoded = address.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        if let appUrl = URL(string: "waze://?q=\(encoded)&navigate=yes"),
           UIApplication.shared.canOpenURL(appUrl) {
            UIApplication.shared.open(appUrl)
            return
        }
        if let webUrl = URL(string: "https://waze.com/ul?q=\(encoded)&navigate=yes") {
            UIApplication.shared.open(webUrl)
        }
    }
}

// MARK: - LOCK-162 Multi-Line Labeled Structured Address View
struct DriverStructuredAddressRowsView: View {
    var flatVilla: String?
    var building: String?
    var street: String?
    var landmark: String?
    var area: String?
    var city: String?
    var fallbackAddress: String
    var googleMapUrl: String?
    var accentColor: Color = DriverPalette.navBlue

    private var labeledRows: [(label: String, value: String)] {
        var rows: [(String, String)] = []
        func add(_ label: String, _ raw: String?) {
            let clean = DriverSlotFormatter.clean(raw)
            if !clean.isEmpty {
                rows.append((label, clean))
            }
        }
        add("Flat/Villa", flatVilla)
        add("Building/Tower", building)
        add("Street", street)
        add("Landmark", landmark)
        add("Area", area)
        add("City", city)
        return rows
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            let rows = labeledRows
            if !rows.isEmpty {
                ForEach(rows, id: \.label) { row in
                    HStack(alignment: .top, spacing: 6) {
                        Text("\(row.label):")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 92, alignment: .leading)
                        Text(row.value)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                let trimmedFallback = DriverSlotFormatter.clean(fallbackAddress)
                if rows.count <= 2 && !trimmedFallback.isEmpty {
                    Text(trimmedFallback)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 1)
                }
            } else {
                let trimmedFallback = DriverSlotFormatter.clean(fallbackAddress)
                Text(trimmedFallback.isEmpty ? "Address coordinated via Dispatch" : trimmedFallback)
                    .font(.caption)
                    .foregroundStyle(.primary.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let gUrl = googleMapUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
               !gUrl.isEmpty,
               let url = URL(string: gUrl) {
                Button {
                    UIApplication.shared.open(url)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "pin.circle.fill")
                        Text("Google Map Pin Attached")
                        if let coords = DriverGoogleMapURLParser.extractCoordinates(from: gUrl) {
                            Text(String(format: "(%.4f, %.4f)", coords.lat, coords.lng))
                        }
                    }
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(accentColor)
                    .padding(.top, 2)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct DriverJobsView: View {
    @EnvironmentObject private var session: DriverSessionStore
    @EnvironmentObject private var locationTracker: DriverLocationTracker
    @ObservedObject private var bookingStore = DriverBookingStore.shared
    @ObservedObject private var realtime = DriverQueueRealtime.shared
    @ObservedObject private var theme = DriverThemeManager.shared

    @State private var selectedTab: Int = 0 // 0 = Active, 1 = Dropped
    @State private var showAllPastTrips: Bool = false
    @State private var actionErrorMessage: String?
    @State private var showNotificationsSheet = false
    @State private var selectedMapTarget: DriverMapDestination?
    @State private var activeChatThread: DriverQuickChatTarget?
    @State private var openingChatKey: String?
    @State private var showClaimedConflictAlert = false
    @State private var claimedConflictMessage = "This dispatch was just claimed by another driver"

    private var activeBookings: [DriverCachedBooking] {
        bookingStore.activeBookings
    }

    private var droppedBookings: [DriverCachedBooking] {
        showAllPastTrips ? bookingStore.allDroppedBookings : bookingStore.droppedBookings
    }

    private var displayTotal: Int {
        let combined = activeBookings.count + droppedBookings.count
        if session.dailyAppointmentsOnly && !session.isPercentageDriver {
            return combined
        }
        return bookingStore.totalAppointments > 0 ? max(bookingStore.totalAppointments, combined) : combined
    }

    private var combinedError: String? {
        actionErrorMessage ?? bookingStore.lastErrorMessage
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Top Header Bar with Duty Switch, Soketi Live Badge & Notifications Bell
                VStack(spacing: 10) {
                    if !locationTracker.hasPermission {
                        Button {
                            locationTracker.requestPermissionWithDisclosure()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "location.fill")
                                    .font(.headline)
                                    .foregroundStyle(DriverPalette.coral)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Live Route Location Required")
                                        .font(.caption.bold())
                                        .foregroundStyle(.primary)
                                    Text("Needed for live route tracking and customer ETAs")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("Enable")
                                    .font(.caption.bold())
                                    .foregroundStyle(DriverPalette.coral)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(DriverPalette.coral.opacity(0.10))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(DriverPalette.coral.opacity(0.30), lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }

                    HStack(alignment: .center, spacing: 6) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Jobs & Dispatch")
                                .font(.title3.bold())
                                .lineLimit(1)
                                .minimumScaleFactor(0.80)
                                .layoutPriority(1)
                            HStack(spacing: 6) {
                                Text(bookingStore.scheduleDate.isEmpty ? "Today's Jobs" : "UAE Dispatch · \(bookingStore.scheduleDate)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.80)
                                HStack(spacing: 3) {
                                    Circle()
                                        .fill(realtime.isConnected ? DriverPalette.emerald : DriverPalette.amber)
                                        .frame(width: 5, height: 5)
                                    Text(realtime.isConnected ? "LIVE" : "STANDBY")
                                        .font(.system(size: 8.5, weight: .heavy, design: .rounded))
                                        .foregroundStyle(realtime.isConnected ? DriverPalette.emerald : DriverPalette.amber)
                                        .lineLimit(1)
                                }
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background((realtime.isConnected ? DriverPalette.emerald : DriverPalette.amber).opacity(0.12))
                                .clipShape(Capsule())
                            }
                        }

                        Spacer(minLength: 4)

                        HStack(spacing: 5) {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(session.dutyOn ? DriverPalette.emerald : Color.secondary.opacity(0.4))
                                    .frame(width: 7, height: 7)
                                Text(session.dutyOn ? "On" : "Off")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(session.dutyOn ? DriverPalette.emerald : .secondary)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                Toggle("", isOn: Binding(
                                    get: { session.dutyOn },
                                    set: { newValue in
                                        toggleDuty(newValue)
                                    }
                                ))
                                .labelsHidden()
                                .tint(DriverPalette.emerald)
                                .scaleEffect(0.88)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color(.secondarySystemGroupedBackground))
                            .clipShape(Capsule())
                            .fixedSize(horizontal: true, vertical: false)

                            Button {
                                theme.toggle()
                            } label: {
                                Image(systemName: theme.isDark ? "sun.max.fill" : "moon.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .frame(width: 32, height: 32)
                                    .background(Color(.secondarySystemGroupedBackground))
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Toggle Theme")

                            Button {
                                showNotificationsSheet = true
                            } label: {
                                ZStack(alignment: .topTrailing) {
                                    Image(systemName: "bell.fill")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .frame(width: 32, height: 32)
                                        .background(Color(.secondarySystemGroupedBackground))
                                        .clipShape(Circle())

                                    if session.unreadNotifications > 0 {
                                        Text(session.unreadNotifications > 99 ? "99+" : "\(session.unreadNotifications)")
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
                    }

                    // Total Appointments & UAE Schedule Banner
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Total Appointments: \(displayTotal)")
                                .font(.footnote.bold())
                            Text(bookingStore.scheduleDate.isEmpty ? "Today's UAE Schedule" : "UAE Schedule · \(bookingStore.scheduleDate)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        HStack(spacing: 6) {
                            Text("Active: \(activeBookings.count)")
                                .font(.caption2.bold())
                                .foregroundStyle(DriverPalette.coral)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(DriverPalette.coral.opacity(0.12))
                                .clipShape(Capsule())

                            Text("Dropped: \(droppedBookings.count)")
                                .font(.caption2.bold())
                                .foregroundStyle(DriverPalette.emerald)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(DriverPalette.emerald.opacity(0.12))
                                .clipShape(Capsule())
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                    // Active vs Dropped Segmented Tabs
                    Picker("Booking Filter", selection: $selectedTab) {
                        Text("Active (\(activeBookings.count))").tag(0)
                        Text("Dropped (\(droppedBookings.count))").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: selectedTab) { _, _ in
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }

                    if selectedTab == 1 {
                        Picker("History Scope", selection: $showAllPastTrips) {
                            Text("Today (\(bookingStore.droppedBookings.count))").tag(false)
                            Text("All Past Trips (\(bookingStore.allDroppedBookings.count))").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: showAllPastTrips) { _, _ in
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 8)
                .background(DriverTheme.surface)

                if let err = combinedError {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(DriverPalette.amber)
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Spacer()
                        Button("Retry") {
                            actionErrorMessage = nil
                            Task { await bookingStore.refreshAll(refreshDuty: false) }
                        }
                        .font(.caption.bold())
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(DriverPalette.amber.opacity(0.10))
                }

                ScrollView {
                    LazyVStack(spacing: 12) {
                        // Urgent Broadcast / Dispatch Alert Banner (`bookingStore.broadcastJobs` — Android `IncomingDispatchActivity` Parity)
                        if selectedTab == 0 && !bookingStore.broadcastJobs.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 8) {
                                    Image(systemName: "bolt.horizontal.circle.fill")
                                        .font(.headline)
                                        .foregroundStyle(.white)
                                    Text("URGENT DISPATCH BROADCAST")
                                        .font(.system(size: 12, weight: .heavy, design: .rounded))
                                        .foregroundStyle(.white)
                                        .tracking(0.5)
                                    Spacer()
                                    Text("\(bookingStore.broadcastJobs.count) Urgent")
                                        .font(.caption2.weight(.heavy))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.white.opacity(0.22))
                                        .clipShape(Capsule())
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background(DriverPalette.coralGradient)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                                ForEach(driverStableRows(bookingStore.broadcastJobs) { job in
                                    let jid = job.int("id", fallback: job.int("order_id"))
                                    let kind = job.string("dispatch_type", fallback: job.string("_job_kind", fallback: "service"))
                                    return jid > 0 ? "\(kind)_\(jid)" : job.string("order_code")
                                }) { row in
                                    let job = row.element
                                    DriverUrgentBroadcastJobCardView(
                                        job: job,
                                        onAcceptTrip: { jid, dispatchType in
                                            acceptBroadcastJob(jid, dispatchType: dispatchType)
                                        }
                                    )
                                }
                            }
                        }

                        let list = selectedTab == 0 ? activeBookings : droppedBookings
                        if bookingStore.isLoading && list.isEmpty {
                            ProgressView("Loading UAE dispatch queue…")
                                .padding(.top, 48)
                        } else if list.isEmpty {
                            VStack(spacing: 12) {
                                Image(systemName: selectedTab == 0 ? "car.rear.and.tire.marks" : "checkmark.seal.fill")
                                    .font(.system(size: 44))
                                    .foregroundStyle(selectedTab == 0 ? DriverPalette.navBlue : DriverPalette.emerald)
                                Text(selectedTab == 0 ? "No Active Jobs Right Now" : "No Dropped Bookings")
                                    .font(.headline)
                                Text(selectedTab == 0
                                     ? "Stay On Duty to receive live specialist & customer transport assignments."
                                     : ((showAllPastTrips || session.isPercentageDriver)
                                        ? "Completed or dropped trips across your fleet history appear here."
                                        : "Today's completed or dropped appointments appear here. Switch to All Past Trips above for earlier history."))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 32)
                            }
                            .padding(.top, 56)
                        } else {
                            ForEach(list) { booking in
                                DriverBookingCardView(
                                    booking: booking,
                                    isOpeningExpertChat: openingChatKey == "expert_\(booking.id)",
                                    isAnyChatOpening: openingChatKey != nil,
                                    onStatusUpdated: { newStatus in
                                        bookingStore.updateLocalStatus(orderId: booking.id, status: newStatus)
                                    },
                                    onRefreshRequested: {
                                        Task { await bookingStore.refreshAll(refreshDuty: false) }
                                    },
                                    onOpenMap: { lat, lng, label in
                                        selectedMapTarget = DriverMapDestination(latitude: lat, longitude: lng, label: label)
                                    },
                                    onOpenExpertChat: { targetBooking in
                                        openExpertChat(for: targetBooking)
                                    }
                                )
                            }
                        }

                        // LOCK-164 Canonical Safe AdMob Banner — Strictly Bookings List Footer Only (NEVER on Map or Active Navigation Modals)
                        DriverSafeAdMobBannerView()
                            .padding(.top, 4)
                    }
                    .padding(16)
                }
                .refreshable {
                    await bookingStore.refreshAll(refreshDuty: true)
                }
            }
            .background(DriverTheme.background)
            .sheet(isPresented: $showNotificationsSheet) {
                DriverNotificationsSheetView()
                    .environmentObject(DriverSessionStore.shared)
                    .environment(DriverAuthStore.shared)
            }
            .sheet(item: $selectedMapTarget) { dest in
                DriverMapSheetView(destination: dest)
            }
            .sheet(item: $activeChatThread) { chat in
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
            .onAppear {
                consumeRequestedSubTabIfNeeded()
                realtime.connectIfNeeded()
                Task { await bookingStore.refreshAll(refreshDuty: true) }
            }
            .onChange(of: session.requestedJobsSubTab) { _, _ in
                consumeRequestedSubTabIfNeeded()
            }
            .onChange(of: session.requestedPastTripsAllHistory) { _, _ in
                consumeRequestedSubTabIfNeeded()
            }
            .onReceive(NotificationCenter.default.publisher(for: .driverUrgentDispatchReceived)) { _ in
                selectedTab = 0
            }
            .alert("Dispatch Unavailable", isPresented: $showClaimedConflictAlert) {
                Button("OK", role: .cancel) {
                    Task { await bookingStore.refreshAll(refreshDuty: false) }
                }
            } message: {
                Text(claimedConflictMessage)
            }
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 15_000_000_000)
                    if Task.isCancelled { break }
                    if DriverApiClient.isAppInForeground {
                        await bookingStore.refreshAll(refreshDuty: false)
                    }
                }
            }
        }
    }

    private func consumeRequestedSubTabIfNeeded() {
        if session.requestedPastTripsAllHistory {
            showAllPastTrips = true
            session.requestedPastTripsAllHistory = false
        }
        if let sub = session.requestedJobsSubTab {
            selectedTab = sub
            session.requestedJobsSubTab = nil
        }
    }

    private func toggleDuty(_ want: Bool) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let previousDuty = session.dutyOn
        actionErrorMessage = nil
        if want && !locationTracker.hasPermission {
            locationTracker.requestPermissionWithDisclosure()
        }
        session.setDuty(want)
        Task {
            do {
                _ = try await DriverApiClient.shared.post("/driver/duty", body: [
                    "duty_on": want,
                    "online": want ? 1 : 0
                ])
            } catch {
                await MainActor.run {
                    session.setDuty(previousDuty)
                    self.actionErrorMessage = error.localizedDescription
                }
            }
        }
    }

    private func acceptBroadcastJob(_ jobId: Int, dispatchType: String = "service") {
        guard jobId > 0 else { return }
        actionErrorMessage = nil
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        Task {
            do {
                try await bookingStore.acceptBroadcastOrder(jobId, dispatchType: dispatchType)
            } catch {
                await MainActor.run {
                    let msg = error.localizedDescription
                    let lower = msg.lowercased()
                    let isConflict: Bool = {
                        if case DriverApiError.message(_, let code) = error, code == 409 {
                            return true
                        }
                        return lower.contains("already") || lower.contains("taken") || lower.contains("claimed")
                    }()
                    if isConflict {
                        self.claimedConflictMessage = "This dispatch was just claimed by another driver"
                        self.actionErrorMessage = self.claimedConflictMessage
                        self.showClaimedConflictAlert = true
                        Task { await bookingStore.refreshAll(refreshDuty: false) }
                    } else {
                        self.actionErrorMessage = msg
                    }
                }
            }
        }
    }

    private func openExpertChat(for booking: DriverCachedBooking) {
        guard openingChatKey == nil else { return }
        openingChatKey = "expert_\(booking.id)"
        Task {
            let conv: DriverConversation
            if booking.staffUserId > 0 {
                conv = await DriverChatResolution.resolveUserConversation(
                    userId: booking.staffUserId,
                    fallbackTitle: booking.staffName,
                    fallbackPhone: booking.staffPhone,
                    orderId: booking.id
                )
            } else {
                conv = await DriverChatResolution.resolveOrderConversation(
                    orderId: booking.id,
                    staffUserId: booking.staffUserId,
                    fallbackTitle: booking.staffName,
                    fallbackPhone: booking.staffPhone
                )
            }
            await MainActor.run {
                self.openingChatKey = nil
                self.activeChatThread = DriverQuickChatTarget(
                    conversationId: conv.conversationId,
                    uuid: conv.uuid,
                    title: conv.title,
                    peerPhone: conv.peerPhone.isEmpty ? booking.staffPhone : conv.peerPhone,
                    peerUserId: conv.peerUserId > 0 ? conv.peerUserId : booking.staffUserId,
                    orderId: booking.id,
                    targetRole: "staff"
                )
            }
        }
    }
}

struct DriverQuickChatTarget: Identifiable {
    let id = UUID()
    var conversationId: Int = 0
    let uuid: String
    let title: String
    var peerPhone: String = ""
    var peerUserId: Int = 0
    var orderId: Int = 0
    var shipmentId: Int = 0
    var targetRole: String = "staff"
}

struct DriverMapDestination: Identifiable {
    let id = UUID()
    let latitude: Double
    let longitude: Double
    let label: String
}

// MARK: - 2-Box Dispatch Booking Card (`1. PICKUP SPECIALIST` + `2. CUSTOMER DESTINATION` + LOCK-140 Privacy + LOCK-162 Structured Address + AUTO-05 Leg-2 Return)
private struct DriverBookingCardView: View {
    let booking: DriverCachedBooking
    var isOpeningExpertChat: Bool = false
    var isAnyChatOpening: Bool = false
    let onStatusUpdated: (String) -> Void
    let onRefreshRequested: () -> Void
    let onOpenMap: (Double, Double, String) -> Void
    let onOpenExpertChat: (DriverCachedBooking) -> Void

    @State private var localStatus: String = ""
    @State private var isUpdatingStatus = false
    @State private var showPickupNavSheet = false
    @State private var showNavSheet = false

    // POD Capture States
    @State private var showPodSheet = false
    @State private var completeAfterPodUpload = false
    @State private var showPodCamera = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var podImageData: Data?
    @State private var podOtp: String = ""
    @State private var podComment: String = ""
    @State private var isUploadingPod = false
    @State private var podFeedback: String?

    private var currentStatus: String {
        localStatus.isEmpty ? booking.effectiveStatus : localStatus
    }

    private var normStatus: String {
        currentStatus
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "-", with: "_")
    }

    private var isDroppedOrComplete: Bool {
        ["complete", "completed", "dropped", "cancelled", "canceled", "delivered", "return_completed"].contains(normStatus)
    }

    private var resolvedPickupCoords: (Double, Double)? {
        if let lat = booking.pickupLat, let lng = booking.pickupLng, !lat.isNaN, !lng.isNaN, (lat != 0 || lng != 0) {
            return (lat, lng)
        }
        if let parsed = DriverGoogleMapURLParser.extractCoordinates(from: booking.pickupGoogleMapUrl) {
            return (parsed.lat, parsed.lng)
        }
        return nil
    }

    private var resolvedDestCoords: (Double, Double)? {
        if let lat = booking.latitude, let lng = booking.longitude, !lat.isNaN, !lng.isNaN, (lat != 0 || lng != 0) {
            return (lat, lng)
        }
        if let parsed = DriverGoogleMapURLParser.extractCoordinates(from: booking.googleMapUrl) {
            return (parsed.lat, parsed.lng)
        }
        return nil
    }

    var body: some View {
        let formattedSlot = DriverSlotFormatter.formatSlotWithAmPm(booking.timeSlot)
        let zoneDisplay = [DriverSlotFormatter.clean(booking.area), DriverSlotFormatter.clean(booking.emirate)]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        let destinationText = zoneDisplay.isEmpty ? "UAE Dispatch Zone" : zoneDisplay
        let pickupText = booking.pickupAddress.isEmpty ? "Lipslay UAE Salon Dispatch Hub" : booking.pickupAddress

        VStack(alignment: .leading, spacing: 12) {
            // Card Header: Order #, Status & Emirate/Area Pill
            HStack(alignment: .center) {
                HStack(spacing: 6) {
                    Text("#\(booking.id)")
                        .font(.headline.bold())
                    Text("·")
                        .foregroundStyle(.secondary)
                    Text(currentStatus.replacingOccurrences(of: "_", with: " ").capitalized)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(isDroppedOrComplete ? DriverPalette.emerald : DriverPalette.coral)
                }
                Spacer()
                let areaBadge = !booking.area.isEmpty ? booking.area : booking.emirate
                if !areaBadge.isEmpty {
                    Text(areaBadge)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(DriverPalette.navBlue)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(DriverPalette.navBlue.opacity(0.11))
                        .clipShape(Capsule())
                        .lineLimit(1)
                }
            }

            // Date, Slot & Service Summary Chips
            HStack(spacing: 8) {
                if !booking.date.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "calendar")
                            .font(.caption2)
                            .foregroundStyle(DriverPalette.coral)
                        Text(booking.date)
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(DriverPalette.coral.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                }

                if !formattedSlot.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "clock.fill")
                            .font(.caption2)
                            .foregroundStyle(DriverPalette.navBlue)
                        Text(formattedSlot)
                            .font(.caption.weight(.medium))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color(.tertiarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                }

                if !booking.paymentMethod.isEmpty {
                    Text(booking.paymentMethod.uppercased())
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Color(.tertiarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
            }

            if !booking.serviceSummary.isEmpty {
                Text(booking.serviceSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            // =========================================================================
            // BOX 1: 1. PICKUP SPECIALIST (`LOCK-162` Structured Rows + WebRTC Call + Chat + Navigate)
            // =========================================================================
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label("1. PICKUP SPECIALIST", systemImage: "person.badge.shield.checkmark.fill")
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .foregroundStyle(DriverPalette.navBlue)
                    Spacer()
                    Button {
                        showPickupNavSheet = true
                    } label: {
                        Label("Navigate", systemImage: "location.north.line.fill")
                            .font(.caption2.bold())
                            .foregroundStyle(DriverPalette.navBlue)
                    }
                    .buttonStyle(.plain)
                }

                HStack(alignment: .top, spacing: 10) {
                    DriverAvatarView(url: booking.staffAvatar, name: booking.staffName, size: 42)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(booking.staffName)
                            .font(.subheadline.bold())
                            .foregroundStyle(.primary)

                        DriverStructuredAddressRowsView(
                            flatVilla: booking.pickupFlatVilla,
                            building: booking.pickupBuildingName,
                            street: booking.pickupStreet,
                            landmark: booking.pickupLandmark,
                            area: booking.pickupArea,
                            city: booking.pickupEmirate,
                            fallbackAddress: pickupText,
                            googleMapUrl: booking.pickupGoogleMapUrl,
                            accentColor: DriverPalette.navBlue
                        )
                    }
                    Spacer(minLength: 0)
                }

                HStack(spacing: 8) {
                    DriverSecondaryButton(title: "Call", icon: "phone.fill", tint: DriverPalette.emerald) {
                        Task {
                            await DriverVoipCallManager.shared.startOutgoingCall(
                                peerUserId: booking.staffUserId > 0 ? booking.staffUserId : booking.staffId,
                                peerName: booking.staffName,
                                peerAvatar: booking.staffAvatar,
                                orderId: booking.id,
                                isVideo: false
                            )
                        }
                    }

                    DriverSecondaryButton(
                        title: "Chat",
                        icon: "bubble.left.and.bubble.right.fill",
                        tint: DriverPalette.navBlue,
                        isLoading: isOpeningExpertChat,
                        disabled: isAnyChatOpening
                    ) {
                        onOpenExpertChat(booking)
                    }
                }
            }
            .padding(12)
            .background(DriverPalette.navBlue.opacity(0.07))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(DriverPalette.navBlue.opacity(0.22), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            // =========================================================================
            // BOX 2: 2. CUSTOMER DESTINATION (`LOCK-14` Zero Customer PII — Time, Area/Zone & GPS Lat/Lng ONLY)
            // =========================================================================
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label("2. CUSTOMER DESTINATION", systemImage: "mappin.and.ellipse")
                        .font(.system(size: 11, weight: .heavy, design: .rounded))
                        .foregroundStyle(DriverPalette.coral)
                    Spacer()
                }

                VStack(alignment: .leading, spacing: 5) {
                    if !formattedSlot.isEmpty {
                        HStack(alignment: .top, spacing: 6) {
                            Text("Time:")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.secondary)
                                .frame(width: 92, alignment: .leading)
                            Text(formattedSlot)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.primary)
                        }
                    }

                    HStack(alignment: .top, spacing: 6) {
                        Text("Area / Zone:")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 92, alignment: .leading)
                        Text(destinationText)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    HStack(alignment: .top, spacing: 6) {
                        Text("GPS:")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 92, alignment: .leading)
                        if !isDroppedOrComplete, let (dlat, dlng) = resolvedDestCoords {
                            Text(String(format: "%.5f, %.5f", dlat, dlng))
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .foregroundStyle(DriverPalette.navBlue)
                        } else {
                            Text(isDroppedOrComplete ? "Coordinates scrubbed after completion" : "GPS coordinates pending")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                DriverSecondaryButton(title: "Navigate", icon: "location.north.line.fill", tint: DriverPalette.navBlue) {
                    showNavSheet = true
                }
            }
            .padding(12)
            .background(Color(.tertiarySystemGroupedBackground))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(DriverPalette.coral.opacity(0.22), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            // 5-Step Status Timeline
            DriverStatusTimeline(currentStatus: currentStatus)

            // Primary Stage Progression Button (`en_route` -> `arrived` -> `picked_up` -> `completed` + `AUTO-05` Leg-2 Return)
            if ["en_route", "on_the_way", "traveling", "coming"].contains(normStatus) {
                DriverPrimaryButton(title: "Arrived at Pickup / Location", icon: "mappin.circle.fill", isLoading: isUpdatingStatus) {
                    progressStatus("arrived")
                }
            } else if ["arrived", "waiting"].contains(normStatus) {
                DriverPrimaryButton(title: "Picked Up Specialist", icon: "figure.walk.arrival", isLoading: isUpdatingStatus) {
                    progressStatus("picked_up")
                }
            } else if ["in_progress", "picked_up"].contains(normStatus) {
                DriverPrimaryButton(
                    title: booking.podProofs.isEmpty ? "Upload POD & Complete Drop-Off" : "Complete Drop-Off",
                    icon: "checkmark.circle.fill",
                    isLoading: isUpdatingStatus
                ) {
                    if booking.podProofs.isEmpty {
                        completeAfterPodUpload = true
                        showPodSheet = true
                    } else {
                        progressStatus("completed")
                    }
                }
            } else if ["return_pending", "return_assigned"].contains(normStatus) {
                DriverPrimaryButton(title: "Start Specialist Return (Leg 2)", icon: "arrow.uturn.backward.circle.fill", isLoading: isUpdatingStatus, useNavy: true) {
                    DriverLocationTracker.shared.startTrackingIfPermitted()
                    progressStatus("return_started")
                }
            } else if normStatus == "return_started" {
                DriverPrimaryButton(title: "Complete Specialist Return (Leg 2)", icon: "checkmark.seal.fill", isLoading: isUpdatingStatus, useNavy: true) {
                    progressStatus("return_completed")
                }
            } else if normStatus == "return_completed" {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(DriverPalette.emerald)
                    Text("Leg-2 Specialist Return Completed")
                        .font(.caption.bold())
                        .foregroundStyle(DriverPalette.emerald)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(DriverPalette.emerald.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            } else if isDroppedOrComplete {
                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(DriverPalette.emerald)
                        Text("Appointment Completed & Dropped")
                            .font(.caption.bold())
                            .foregroundStyle(DriverPalette.emerald)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(DriverPalette.emerald.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                    if normStatus != "cancelled" && normStatus != "canceled" {
                        DriverSecondaryButton(
                            title: "Leg-2: Start Specialist Return Pickup",
                            icon: "arrow.uturn.backward.circle.fill",
                            tint: DriverPalette.navBlue,
                            isLoading: isUpdatingStatus
                        ) {
                            DriverLocationTracker.shared.startTrackingIfPermitted()
                            progressStatus("return_started")
                        }
                    }
                }
            } else {
                DriverPrimaryButton(title: "Start Journey", icon: "location.north.line.fill", isLoading: isUpdatingStatus) {
                    DriverLocationTracker.shared.startTrackingIfPermitted()
                    progressStatus("en_route")
                }
            }

            // Photo Proof of Delivery (POD) Button
            if ["arrived", "waiting", "in_progress", "picked_up", "complete", "completed", "dropped", "return_started", "return_completed"].contains(normStatus) {
                DriverSecondaryButton(title: "Capture Photo Proof (POD)", icon: "camera.fill", tint: DriverPalette.amber) {
                    completeAfterPodUpload = false
                    showPodSheet = true
                }
            }

            ForEach(booking.podProofs, id: \.self) { proof in
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(DriverPalette.emerald)
                    Text(proof)
                        .font(.caption2)
                        .foregroundStyle(DriverPalette.emerald)
                }
            }

            if let podFeedback {
                Text(podFeedback)
                    .font(.caption2.bold())
                    .foregroundStyle(podFeedback.lowercased().contains("added") || podFeedback.lowercased().contains("uploaded") ? DriverPalette.emerald : DriverPalette.danger)
            }
        }
        .padding(15)
        .background(DriverTheme.surface)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(DriverTheme.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onAppear {
            localStatus = booking.effectiveStatus
        }
        .onChange(of: booking.driverStatus) { _, updated in
            if !updated.isEmpty {
                localStatus = updated
            }
        }
        .confirmationDialog("Navigate to Specialist Pickup", isPresented: $showPickupNavSheet, titleVisibility: .visible) {
            if let (plat, plng) = resolvedPickupCoords {
                Button("In-App Route Map") {
                    onOpenMap(plat, plng, pickupText)
                }
            }
            Button("Apple Maps") {
                DriverMultiMapLauncher.openAppleMaps(lat: booking.pickupLat, lng: booking.pickupLng, address: pickupText, googleMapUrl: booking.pickupGoogleMapUrl)
            }
            Button("Google Maps") {
                DriverMultiMapLauncher.openGoogleMaps(lat: booking.pickupLat, lng: booking.pickupLng, address: pickupText, googleMapUrl: booking.pickupGoogleMapUrl)
            }
            Button("Waze Navigation") {
                DriverMultiMapLauncher.openWaze(lat: booking.pickupLat, lng: booking.pickupLng, address: pickupText, googleMapUrl: booking.pickupGoogleMapUrl)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(pickupText)
        }
        .confirmationDialog("Navigate to Destination", isPresented: $showNavSheet, titleVisibility: .visible) {
            if let (dlat, dlng) = resolvedDestCoords {
                Button("In-App Route Map") {
                    onOpenMap(dlat, dlng, destinationText.isEmpty ? "Order #\(booking.id)" : destinationText)
                }
            }
            Button("Apple Maps") {
                DriverMultiMapLauncher.openAppleMaps(lat: booking.latitude, lng: booking.longitude, address: destinationText, googleMapUrl: booking.googleMapUrl)
            }
            Button("Google Maps") {
                DriverMultiMapLauncher.openGoogleMaps(lat: booking.latitude, lng: booking.longitude, address: destinationText, googleMapUrl: booking.googleMapUrl)
            }
            Button("Waze Navigation") {
                DriverMultiMapLauncher.openWaze(lat: booking.latitude, lng: booking.longitude, address: destinationText, googleMapUrl: booking.googleMapUrl)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(destinationText.isEmpty ? "Order #\(booking.id)" : destinationText)
        }
        .sheet(isPresented: $showPodSheet) {
            NavigationStack {
                Form {
                    Section("Capture Proof of Delivery (Order #\(booking.id))") {
                        Button {
                            showPodCamera = true
                        } label: {
                            Label("Open 0.5x–3x Camera Studio", systemImage: "camera.aperture")
                                .font(.subheadline.bold())
                                .foregroundStyle(DriverPalette.coral)
                        }

                        PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                            Label(podImageData == nil ? "Pick Photo from Library" : "Change Selected Photo", systemImage: "photo.on.rectangle")
                        }
                        .onChange(of: selectedPhotoItem) { _, newItem in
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
                                        self.podImageData = compressed
                                        self.selectedPhotoItem = nil
                                    }
                                } else {
                                    await MainActor.run {
                                        self.selectedPhotoItem = nil
                                    }
                                }
                            }
                        }

                        if let podImageData, let uiImg = UIImage(data: podImageData) {
                            Image(uiImage: uiImg)
                                .resizable()
                                .scaledToFill()
                                .frame(height: 190)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }

                    Section("Verification & Notes") {
                        TextField(booking.otpRequired ? "Customer OTP Code (Required)" : "Customer OTP Code (Optional)", text: $podOtp)
                            .keyboardType(.numberPad)
                        TextField("Delivery / pickup note (optional)", text: $podComment)
                    }

                    Section {
                        DriverPrimaryButton(
                            title: "Submit Proof of Delivery",
                            icon: "icloud.and.arrow.up.fill",
                            isLoading: isUploadingPod,
                            disabled: podImageData == nil || (booking.otpRequired && podOtp.trimmingCharacters(in: .whitespaces).isEmpty)
                        ) {
                            submitPod()
                        }
                    }
                }
                .navigationTitle("Proof of Delivery")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showPodSheet = false }
                    }
                }
                .fullScreenCover(isPresented: $showPodCamera) {
                    DriverCameraStudioSheet(
                        title: "POD Proof #\(booking.id)",
                        mode: .photoOnly
                    ) { media in
                        if case .photo(let data) = media {
                            self.podImageData = data
                        }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func progressStatus(_ nextStatus: String) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let previousStatus = currentStatus
        podFeedback = nil
        localStatus = nextStatus
        onStatusUpdated(nextStatus)
        isUpdatingStatus = true
        Task {
            do {
                _ = try await DriverApiClient.shared.updateDriverOrderStatus(orderId: booking.id, status: nextStatus)
                await MainActor.run {
                    self.isUpdatingStatus = false
                    onRefreshRequested()
                }
            } catch {
                await MainActor.run {
                    self.localStatus = previousStatus
                    onStatusUpdated(previousStatus)
                    self.isUpdatingStatus = false
                    self.podFeedback = error.localizedDescription
                }
            }
        }
    }

    private func submitPod() {
        guard let podImageData else { return }
        isUploadingPod = true
        let cleanOtp = podOtp.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = podComment.trimmingCharacters(in: .whitespacesAndNewlines)
        let b64 = podImageData.base64EncodedString()

        Task {
            var uploadedOk = false

            // Primary multipart endpoint: POST /driver/order/pod
            if let mpRes = try? await DriverAPIClient.shared.uploadMultipart(
                "/driver/order/pod",
                fields: [
                    "order_id": "\(booking.id)",
                    "otp": cleanOtp,
                    "note": note,
                    "comment": note
                ],
                fileField: "photo",
                fileName: "pod_\(booking.id)_\(Int(Date().timeIntervalSince1970)).jpg",
                mimeType: "image/jpeg",
                fileData: podImageData
            ) {
                let hasNoErrors = mpRes["errors"] == nil && mpRes["error"] == nil
                let statusOk = (mpRes["status"] as? Bool != false) && (mpRes["ok"] as? Bool != false)
                if hasNoErrors && statusOk && (mpRes.bool("success") || mpRes["pod"] != nil || mpRes["url"] != nil || mpRes["data"] != nil || (mpRes["status"] as? Bool) == true || (mpRes["ok"] as? Bool) == true) {
                    uploadedOk = true
                }
            }

            // Fallback JSON endpoint: POST /driver/order/pod
            if !uploadedOk {
                do {
                    let fbRes = try await DriverApiClient.shared.post(
                        "/driver/order/pod",
                        body: [
                            "order_id": booking.id,
                            "photo_base64": b64,
                            "otp": cleanOtp,
                            "note": note,
                            "comment": note
                        ]
                    )
                    let fbNoErrors = fbRes.raw["errors"] == nil && fbRes.raw["error"] == nil
                    let fbStatusOk = (fbRes.raw["status"] as? Bool != false) && (fbRes.raw["ok"] as? Bool != false)
                    guard fbNoErrors && fbStatusOk else {
                        let msg = fbRes.string("message", fallback: fbRes.string("error", fallback: "Unable to upload proof of delivery."))
                        throw DriverApiError.message(msg, 422)
                    }
                    uploadedOk = true
                } catch {
                    await MainActor.run {
                        self.podFeedback = error.localizedDescription
                        self.isUploadingPod = false
                    }
                    return
                }
            }

            await MainActor.run {
                let stageLabel = (normStatus == "in_progress" || normStatus == "picked_up") ? "Pickup proof" : "Drop proof"
                let summary = note.isEmpty ? stageLabel : "\(stageLabel) · \(note)"
                DriverBookingStore.shared.appendPodProof(orderId: booking.id, proofLabel: summary)
                self.podFeedback = "Proof uploaded"
                self.isUploadingPod = false
                self.showPodSheet = false
                self.podImageData = nil
                self.podOtp = ""
                self.podComment = ""
                if self.completeAfterPodUpload {
                    self.completeAfterPodUpload = false
                    progressStatus("completed")
                } else {
                    onRefreshRequested()
                }
            }
        }
    }
}

// MARK: - In-App Map Sheet + Turn-by-Turn Navigation Launcher (Apple Maps, Google Maps, Waze)
struct DriverMapSheetView: View {
    let destination: DriverMapDestination
    @Environment(\.dismiss) private var dismiss

    @State private var cameraPosition: MapCameraPosition

    init(destination: DriverMapDestination) {
        self.destination = destination
        let coord = CLLocationCoordinate2D(latitude: destination.latitude, longitude: destination.longitude)
        _cameraPosition = State(initialValue: .region(MKCoordinateRegion(
            center: coord,
            span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
        )))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Map(position: $cameraPosition) {
                    Marker(destination.label.isEmpty ? "Destination" : destination.label,
                           coordinate: CLLocationCoordinate2D(latitude: destination.latitude, longitude: destination.longitude))
                    .tint(DriverPalette.coral)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                VStack(spacing: 10) {
                    HStack {
                        Image(systemName: "mappin.circle.fill")
                            .font(.title3)
                            .foregroundStyle(DriverPalette.coral)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(destination.label.isEmpty ? "Delivery Destination" : destination.label)
                                .font(.subheadline.bold())
                            Text(String(format: "%.5f, %.5f", destination.latitude, destination.longitude))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }

                    HStack(spacing: 8) {
                        DriverPrimaryButton(title: "Apple Maps", icon: "arrow.triangle.turn.up.right.circle.fill", useNavy: true) {
                            DriverMultiMapLauncher.openAppleMaps(lat: destination.latitude, lng: destination.longitude, address: destination.label)
                        }

                        DriverPrimaryButton(title: "Google Maps", icon: "globe") {
                            DriverMultiMapLauncher.openGoogleMaps(lat: destination.latitude, lng: destination.longitude, address: destination.label)
                        }
                    }

                    DriverSecondaryButton(title: "Open in Waze Navigation", icon: "car.circle.fill", tint: DriverPalette.navBlue) {
                        DriverMultiMapLauncher.openWaze(lat: destination.latitude, lng: destination.longitude, address: destination.label)
                    }
                }
                .padding(16)
                .background(Color(.systemBackground))
            }
            .navigationTitle("Route Map")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Driver Notifications Sheet (Matches NotificationsScreen in Screens.kt + LOCK-151 Delete & Clear All)
struct DriverNotificationsSheetView: View {
    @EnvironmentObject private var session: DriverSessionStore
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [DriverJSON] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if isLoading && rows.isEmpty {
                    ProgressView("Loading notifications…")
                } else if let err = errorMessage, rows.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 38))
                            .foregroundStyle(DriverPalette.amber)
                        Text("Couldn't Load Notifications")
                            .font(.headline)
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                        Button("Retry") {
                            loadNotifications()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(DriverPalette.coral)
                    }
                } else if rows.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "bell.slash.fill")
                            .font(.system(size: 40))
                            .foregroundStyle(.secondary)
                        Text("No notifications yet")
                            .font(.headline)
                        Text("New job assignments and dispatch alerts will appear here.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    List {
                        ForEach(driverStableRows(rows) { n in
                            let nid = n.int("id")
                            return nid > 0 ? "\(nid)" : n.string("uuid", fallback: "\(n.string("title"))_\(n.string("created_at"))")
                        }) { row in
                            let idx = row.index
                            let n = row.element
                            HStack(alignment: .top, spacing: 10) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(n.string("title", fallback: "Dispatch Alert"))
                                        .font(.subheadline.bold())
                                    Text(n.string("body", fallback: n.string("message")))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    let created = n.string("created_at")
                                    if !created.isEmpty {
                                        Text(String(created.prefix(16)))
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    deleteNotification(at: idx, item: n)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                markNotificationRead(item: n)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Notifications")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !rows.isEmpty {
                        Button("Clear All", role: .destructive) {
                            clearAllNotifications()
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                session.unreadNotifications = 0
                loadNotifications()
            }
        }
    }

    private func loadNotifications() {
        isLoading = true
        errorMessage = nil
        Task {
            do {
                let res = try await DriverApiClient.shared.get("/driver/notifications?update=1")
                await MainActor.run {
                    self.rows = res.array("notifications").isEmpty ? res.array("data") : res.array("notifications")
                    self.isLoading = false
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                    self.isLoading = false
                }
            }
        }
    }

    private func markNotificationRead(item: DriverJSON) {
        let nid = item.int("id")
        guard nid > 0 else { return }
        Task {
            _ = try? await DriverApiClient.shared.post("/v1/notifications/mark-read", body: [
                "notification_id": nid,
                "id": nid,
                "ids": [nid]
            ])
        }
    }

    private func deleteNotification(at index: Int, item: DriverJSON) {
        let nid = item.int("id")
        if nid > 0 {
            rows.removeAll { $0.int("id") == nid }
        } else if rows.indices.contains(index) {
            rows.remove(at: index)
        }
        guard nid > 0 else { return }
        Task {
            _ = try? await DriverApiClient.shared.delete("/v1/notifications/\(nid)")
            _ = try? await DriverApiClient.shared.post("/v1/notifications/\(nid)/delete", body: [:])
        }
    }

    private func clearAllNotifications() {
        rows.removeAll()
        Task {
            _ = try? await DriverApiClient.shared.delete("/v1/notifications")
            _ = try? await DriverApiClient.shared.post("/v1/notifications/clear", body: [:])
        }
    }
}

// MARK: - Urgent Broadcast Dispatch Card & Modal (`IncomingDispatchActivity` Parity + `LOCK-14` Zero Customer PII)
struct DriverUrgentBroadcastJobCardView: View {
    let job: DriverJSON
    let onAcceptTrip: (Int, String) -> Void

    @State private var isAccepting = false
    @State private var showNavDialog = false

    private var jobId: Int {
        job.int("id", fallback: job.int("order_id"))
    }

    private var dispatchType: String {
        let raw = job.string(
            "dispatch_type",
            fallback: job.string(
                "job_type",
                fallback: job.string("_job_kind", fallback: job.string("type", fallback: "service"))
            )
        ).lowercased()
        if raw.contains("shop") || raw.contains("salon_kit") { return "shop" }
        if raw.contains("b2b") || raw.contains("wholesale") { return "b2b" }
        return "service"
    }

    private var dispatchBadgeLabel: String? {
        switch dispatchType {
        case "shop": return "SALON KIT"
        case "b2b": return "B2B WHOLESALE"
        default: return nil
        }
    }

    private var staffName: String {
        job.string("staff_name", fallback: job.string("expert_name", fallback: "Salon Specialist"))
    }

    private var pickupAddress: String {
        let p = job.string("pickup_address", fallback: job.string("hub_address"))
        return p.isEmpty ? "Lipslay UAE Salon Dispatch Hub" : p
    }

    private var destinationZone: String {
        job.string(
            "area_label",
            fallback: job.string("area", fallback: job.string("emirate", fallback: job.string("drop_address", fallback: job.string("address"))))
        )
    }

    private var formattedSlot: String {
        DriverSlotFormatter.formatSlotWithAmPm(job.string("time_slot_value", fallback: job.string("time_slot")))
    }

    private var serviceSummary: String {
        job.string("service_summary", fallback: job.string("service_name"))
    }

    private var navLat: Double? {
        let dLat = job.double("latitude", fallback: job.double("lat", fallback: job.double("pickup_latitude", fallback: job.double("pickup_lat", fallback: .nan))))
        return (!dLat.isNaN && dLat != 0) ? dLat : nil
    }

    private var navLng: Double? {
        let dLng = job.double("longitude", fallback: job.double("lng", fallback: job.double("pickup_longitude", fallback: job.double("pickup_lng", fallback: .nan))))
        return (!dLng.isNaN && dLng != 0) ? dLng : nil
    }

    private var navGoogleMapUrl: String? {
        let u = job.string("google_map_url", fallback: job.string("map_url", fallback: job.string("pickup_google_map_url")))
        return u.isEmpty ? nil : u
    }

    private var navAddressLabel: String {
        !destinationZone.isEmpty ? destinationZone : pickupAddress
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                HStack(spacing: 6) {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.caption.bold())
                        .foregroundStyle(DriverPalette.coral)
                    Text("Trip #\(jobId) · \(staffName)")
                        .font(.subheadline.bold())
                        .foregroundStyle(.primary)
                    if let badge = dispatchBadgeLabel {
                        Text(badge)
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(DriverPalette.coral)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(DriverPalette.coral.opacity(0.12))
                            .clipShape(Capsule())
                    }
                }
                Spacer()
                if !formattedSlot.isEmpty {
                    Text(formattedSlot)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(DriverPalette.navBlue)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(DriverPalette.navBlue.opacity(0.12))
                        .clipShape(Capsule())
                }
            }

            if !serviceSummary.isEmpty {
                Text(serviceSummary)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "person.badge.shield.checkmark.fill")
                        .font(.caption2)
                        .foregroundStyle(DriverPalette.navBlue)
                    Text("Pickup: \(pickupAddress)")
                        .font(.caption)
                        .foregroundStyle(.primary.opacity(0.9))
                        .lineLimit(2)
                }
                if !destinationZone.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "mappin.and.ellipse")
                            .font(.caption2)
                            .foregroundStyle(DriverPalette.coral)
                        Text("Drop Zone: \(destinationZone)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }

            HStack(spacing: 10) {
                Button {
                    guard !isAccepting, jobId > 0 else { return }
                    isAccepting = true
                    onAcceptTrip(jobId, dispatchType)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                        isAccepting = false
                    }
                } label: {
                    HStack(spacing: 6) {
                        if isAccepting {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        } else {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption.bold())
                        }
                        Text("Accept Trip")
                            .font(.caption.weight(.heavy))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(DriverPalette.coralGradient)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .disabled(isAccepting || jobId <= 0)

                DriverSecondaryButton(title: "Open Navigation", icon: "location.north.line.fill", tint: DriverPalette.navBlue) {
                    showNavDialog = true
                }
            }
        }
        .padding(13)
        .background(Color(.secondarySystemGroupedBackground))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(DriverPalette.coral.opacity(0.38), lineWidth: 1.2)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .confirmationDialog("Open Route Navigation", isPresented: $showNavDialog, titleVisibility: .visible) {
            Button("Apple Maps") {
                DriverMultiMapLauncher.openAppleMaps(lat: navLat, lng: navLng, address: navAddressLabel, googleMapUrl: navGoogleMapUrl)
            }
            Button("Google Maps") {
                DriverMultiMapLauncher.openGoogleMaps(lat: navLat, lng: navLng, address: navAddressLabel, googleMapUrl: navGoogleMapUrl)
            }
            Button("Waze Navigation") {
                DriverMultiMapLauncher.openWaze(lat: navLat, lng: navLng, address: navAddressLabel, googleMapUrl: navGoogleMapUrl)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(navAddressLabel)
        }
    }
}

struct DriverUrgentDispatchModalView: View {
    let job: DriverJSON
    @EnvironmentObject private var session: DriverSessionStore
    @ObservedObject private var bookingStore = DriverBookingStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var isAccepting = false
    @State private var errorMessage: String?
    @State private var showNavDialog = false
    @State private var showClaimedConflictAlert = false
    @State private var alarmTimer: Timer?

    private var jobId: Int {
        job.int("id", fallback: job.int("order_id"))
    }

    private var dispatchType: String {
        let raw = job.string(
            "dispatch_type",
            fallback: job.string(
                "job_type",
                fallback: job.string("_job_kind", fallback: job.string("type", fallback: "service"))
            )
        ).lowercased()
        if raw.contains("shop") || raw.contains("salon_kit") { return "shop" }
        if raw.contains("b2b") || raw.contains("wholesale") { return "b2b" }
        return "service"
    }

    private var orderCode: String {
        let c = job.string("order_code")
        return c.isEmpty ? "#\(jobId)" : c
    }

    private var staffName: String {
        job.string("staff_name", fallback: job.string("expert_name", fallback: "Salon Specialist"))
    }

    private var pickupAddress: String {
        let p = job.string("pickup_address", fallback: job.string("hub_address"))
        return p.isEmpty ? "Lipslay UAE Salon Dispatch Hub" : p
    }

    private var destinationZone: String {
        let z = job.string(
            "area_label",
            fallback: job.string("area", fallback: job.string("emirate", fallback: job.string("drop_address", fallback: job.string("address"))))
        )
        return z.isEmpty ? "UAE Service Zone" : z
    }

    private var formattedSlot: String {
        DriverSlotFormatter.formatSlotWithAmPm(job.string("time_slot_value", fallback: job.string("time_slot")))
    }

    private var serviceSummary: String {
        job.string("service_summary", fallback: job.string("service_name", fallback: "Express Specialist Dispatch Transfer"))
    }

    private var navLat: Double? {
        let dLat = job.double("latitude", fallback: job.double("lat", fallback: job.double("pickup_latitude", fallback: job.double("pickup_lat", fallback: .nan))))
        return (!dLat.isNaN && dLat != 0) ? dLat : nil
    }

    private var navLng: Double? {
        let dLng = job.double("longitude", fallback: job.double("lng", fallback: job.double("pickup_longitude", fallback: job.double("pickup_lng", fallback: .nan))))
        return (!dLng.isNaN && dLng != 0) ? dLng : nil
    }

    private var navGoogleMapUrl: String? {
        let u = job.string("google_map_url", fallback: job.string("map_url", fallback: job.string("pickup_google_map_url")))
        return u.isEmpty ? nil : u
    }

    private var navAddressLabel: String {
        !destinationZone.isEmpty ? destinationZone : pickupAddress
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    HStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(Color.white.opacity(0.22))
                                .frame(width: 44, height: 44)
                            Image(systemName: "bolt.car.fill")
                                .font(.title3.bold())
                                .foregroundStyle(.white)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("URGENT DISPATCH BROADCAST")
                                .font(.system(size: 12, weight: .heavy, design: .rounded))
                                .foregroundStyle(.white.opacity(0.92))
                                .tracking(0.6)
                            Text("Immediate Driver Assignment Available")
                                .font(.subheadline.bold())
                                .foregroundStyle(.white)
                        }
                        Spacer()
                    }
                    .padding(16)
                    .background(DriverPalette.coralGradient)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Order \(orderCode)")
                                .font(.headline.bold())
                            Spacer()
                            if !formattedSlot.isEmpty {
                                Label(formattedSlot, systemImage: "clock.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(DriverPalette.navBlue)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(DriverPalette.navBlue.opacity(0.12))
                                    .clipShape(Capsule())
                            }
                        }

                        Text(serviceSummary)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)

                        Divider()

                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "person.badge.shield.checkmark.fill")
                                .foregroundStyle(DriverPalette.navBlue)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("1. PICKUP SPECIALIST")
                                    .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                                    .foregroundStyle(DriverPalette.navBlue)
                                Text(staffName)
                                    .font(.subheadline.bold())
                                Text(pickupAddress)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "mappin.and.ellipse")
                                .foregroundStyle(DriverPalette.coral)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("2. DESTINATION ZONE")
                                    .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                                    .foregroundStyle(DriverPalette.coral)
                                Text(destinationZone)
                                    .font(.subheadline.weight(.semibold))
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption.bold())
                            .foregroundStyle(DriverPalette.danger)
                            .multilineTextAlignment(.center)
                    }

                    VStack(spacing: 10) {
                        DriverPrimaryButton(
                            title: "Accept Trip",
                            icon: "checkmark.circle.fill",
                            isLoading: isAccepting,
                            disabled: jobId <= 0
                        ) {
                            acceptTripNow()
                        }

                        DriverSecondaryButton(
                            title: "Open Navigation",
                            icon: "location.north.line.fill",
                            tint: DriverPalette.navBlue
                        ) {
                            showNavDialog = true
                        }

                        Button("Decline & Keep in Queue") {
                            stopDispatchAlarm()
                            bookingStore.dismissUrgentDispatchModal(jobId: jobId)
                            dismiss()
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                    }
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Incoming Dispatch")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if scenePhase == .active {
                    startDispatchAlarm()
                }
            }
            .onDisappear {
                stopDispatchAlarm()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active {
                    stopDispatchAlarm()
                }
            }
            .alert("Dispatch Unavailable", isPresented: $showClaimedConflictAlert) {
                Button("OK", role: .cancel) {
                    dismiss()
                }
            } message: {
                Text("This dispatch was just claimed by another driver")
            }
            .confirmationDialog("Open Route Navigation", isPresented: $showNavDialog, titleVisibility: .visible) {
                Button("Apple Maps") {
                    DriverMultiMapLauncher.openAppleMaps(lat: navLat, lng: navLng, address: navAddressLabel, googleMapUrl: navGoogleMapUrl)
                }
                Button("Google Maps") {
                    DriverMultiMapLauncher.openGoogleMaps(lat: navLat, lng: navLng, address: navAddressLabel, googleMapUrl: navGoogleMapUrl)
                }
                Button("Waze Navigation") {
                    DriverMultiMapLauncher.openWaze(lat: navLat, lng: navLng, address: navAddressLabel, googleMapUrl: navGoogleMapUrl)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(navAddressLabel)
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func startDispatchAlarm() {
        stopDispatchAlarm()
        triggerAlarmPulse()
        alarmTimer = Timer.scheduledTimer(withTimeInterval: 1.8, repeats: true) { _ in
            Task { @MainActor in
                triggerAlarmPulse()
            }
        }
    }

    private func triggerAlarmPulse() {
        AudioServicesPlayAlertSound(1005)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }

    private func stopDispatchAlarm() {
        alarmTimer?.invalidate()
        alarmTimer = nil
    }

    private func acceptTripNow() {
        guard jobId > 0, !isAccepting else { return }
        stopDispatchAlarm()
        errorMessage = nil
        isAccepting = true
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        Task {
            do {
                try await bookingStore.acceptBroadcastOrder(jobId, dispatchType: dispatchType)
                await MainActor.run {
                    self.isAccepting = false
                    session.requestedJobsSubTab = 0
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    self.isAccepting = false
                    let msg = error.localizedDescription
                    let lower = msg.lowercased()
                    let isConflict: Bool = {
                        if case DriverApiError.message(_, let code) = error, code == 409 {
                            return true
                        }
                        return lower.contains("already") || lower.contains("taken") || lower.contains("claimed")
                    }()
                    if isConflict {
                        self.errorMessage = "This dispatch was just claimed by another driver"
                        self.showClaimedConflictAlert = true
                    } else {
                        self.errorMessage = msg
                    }
                }
            }
        }
    }
}
