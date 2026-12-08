import SwiftUI

/// Bookings list (`BookingsScreen.kt` parity + 4-digit `startOtp` badge + tap to open `BookingDetailView`).
struct BookingsView: View {
    var initialOrderId: Int? = nil

    @ObservedObject private var vm = AppEnvironment.shared.bookings
    @ObservedObject private var session = SessionStore.shared
    @State private var selectedFilter: String = "All"
    @State private var deepLinkedBooking: Booking?
    @State private var didOpenInitialOrder = false

    private let filters = ["All", "Upcoming", "Completed", "Cancelled"]

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                LipslayBackBar(title: "My Bookings")

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(filters, id: \.self) { f in
                            let active = selectedFilter == f
                            Button {
                                selectedFilter = f
                            } label: {
                                Text(f)
                                    .font(.labelLarge)
                                    .foregroundColor(active ? .white : LipslayPalette.ink)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 8)
                                    .background(active ? LipslayPalette.coral : LipslayPalette.surface2)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                }

                if !session.isLoggedIn {
                    LipslayEmptyState(
                        icon: "person.crop.circle.badge.checkmark",
                        title: "Sign In to View Your Bookings",
                        subtitle: "Sign in to view upcoming appointments, 4-digit Start OTPs, and live specialist tracking."
                    )
                } else if vm.isLoading && vm.bookings.isEmpty {
                    ProgressView().padding(.top, 40)
                } else if filteredBookings.isEmpty {
                    LipslayEmptyState(icon: "calendar.badge.clock", title: "No bookings found", subtitle: vm.error)
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(filteredBookings) { booking in
                            NavigationLink {
                                BookingDetailView(booking: booking)
                            } label: {
                                BookingCard(booking: booking)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
            .padding(.bottom, 20)
        }
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .refreshable { await vm.load() }
        .task {
            await vm.load()
            openInitialOrderIfNeeded()
        }
        .onChange(of: vm.bookings.count) { _, _ in
            openInitialOrderIfNeeded()
        }
        .navigationDestination(isPresented: Binding(
            get: { deepLinkedBooking != nil },
            set: { if !$0 { deepLinkedBooking = nil } }
        )) {
            if let booking = deepLinkedBooking {
                BookingDetailView(booking: booking)
            }
        }
        .navigationBarHidden(true)
    }

    private func openInitialOrderIfNeeded() {
        guard !didOpenInitialOrder, let targetId = initialOrderId, targetId > 0 else { return }
        if let match = vm.bookings.first(where: { $0.id == targetId }) {
            didOpenInitialOrder = true
            deepLinkedBooking = match
        }
    }

    private var filteredBookings: [Booking] {
        switch selectedFilter {
        case "Upcoming":
            return vm.bookings.filter {
                let s = $0.status.lowercased()
                return !s.contains("complete") && !s.contains("cancel") && !s.contains("reject")
            }
        case "Completed":
            return vm.bookings.filter { $0.status.lowercased().contains("complete") }
        case "Cancelled":
            return vm.bookings.filter {
                let s = $0.status.lowercased()
                return s.contains("cancel") || s.contains("reject")
            }
        default:
            return vm.bookings
        }
    }
}

struct BookingCard: View {
    let booking: Booking

    var body: some View {
        let sLower = booking.status.lowercased()
        let isActive = !sLower.contains("complete") && !sLower.contains("cancel") && !sLower.contains("reject")

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(booking.service.isEmpty ? "Booking" : booking.service)
                    .font(.titleMedium).foregroundColor(LipslayPalette.ink).lineLimit(1)
                Spacer()
                StatusPill(status: booking.status)
            }
            HStack(spacing: 10) {
                if !booking.code.isEmpty {
                    Text("#\(booking.code)").font(.labelMedium).foregroundColor(LipslayPalette.navBlue)
                }
                if isActive && !booking.startOtp.isEmpty {
                    Text("OTP: \(booking.startOtp)")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundColor(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(LipslayPalette.emerald)
                        .clipShape(Capsule())
                }
            }
            HStack(spacing: 12) {
                Label(booking.date, systemImage: "calendar").font(.bodySmall).foregroundColor(LipslayPalette.mute)
                if !booking.time.isEmpty {
                    Label(booking.time, systemImage: "clock").font(.bodySmall).foregroundColor(LipslayPalette.mute)
                }
            }
            if !booking.area.isEmpty {
                Label("\(booking.area)\(booking.city.isEmpty ? "" : ", \(booking.city)")", systemImage: "mappin")
                    .font(.bodySmall).foregroundColor(LipslayPalette.mute)
            }
            if let expert = booking.expertName, !expert.isEmpty {
                Label(expert, systemImage: "person").font(.bodySmall).foregroundColor(LipslayPalette.mute)
            }
            HStack {
                if booking.price > 0 {
                    Text("AED \(Money.format(booking.price))")
                        .font(.titleSmall).foregroundColor(LipslayPalette.coral)
                }
                Spacer()
                Text("View & Track →")
                    .font(.labelMedium)
                    .foregroundColor(LipslayPalette.navBlue)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }
}
