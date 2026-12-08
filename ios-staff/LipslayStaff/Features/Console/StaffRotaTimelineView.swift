import SwiftUI

// MARK: - 14-Day Staff Rota & Holiday Conflict Timeline (`/staff/rota`)

private struct StaffRotaStripDate: Identifiable, Hashable {
    var id: String { isoDate }
    let isoDate: String
    let dayOfWeek: String
    let dayNumber: String
    let monthShort: String
    let fullDisplay: String
}

private struct StaffRotaBookingItem: Identifiable {
    let id: Int
    let dateIso: String
    let timeWindow: String
    let sortKey: String
    let durationMinutes: Int
    let serviceTitle: String
    let customerName: String
    let areaLabel: String
    let status: String
    let totalAmount: Double
    let hasHolidayConflict: Bool
    let conflictNote: String
    let rawDict: [String: Any]
}

struct StaffRotaTimelineView: View {
    var embedded: Bool = false

    init(embedded: Bool = false) {
        self.embedded = embedded
    }

    @State private var selectedDateIso: String = StaffRotaTimelineView.todayIso()
    @State private var bookings: [StaffRotaBookingItem] = []
    @State private var holidayDates: Set<String> = []
    @State private var conflictDates: Set<String> = []
    @State private var conflictNotesByDate: [String: String] = [:]
    @State private var allFetchedBookings: [StaffRotaBookingItem] = []
    @State private var isLoading: Bool = true
    @State private var errorBanner: String?

    private let fourteenDays: [StaffRotaStripDate] = StaffRotaTimelineView.buildFourteenDays()

    private static func todayIso() -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: Date())
    }

    private static func buildFourteenDays() -> [StaffRotaStripDate] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let isoFmt = DateFormatter()
        isoFmt.locale = Locale(identifier: "en_US_POSIX")
        isoFmt.dateFormat = "yyyy-MM-dd"

        let dowFmt = DateFormatter()
        dowFmt.locale = Locale(identifier: "en_US_POSIX")
        dowFmt.dateFormat = "EEE"

        let dayFmt = DateFormatter()
        dayFmt.locale = Locale(identifier: "en_US_POSIX")
        dayFmt.dateFormat = "dd"

        let monFmt = DateFormatter()
        monFmt.locale = Locale(identifier: "en_US_POSIX")
        monFmt.dateFormat = "MMM"

        let fullFmt = DateFormatter()
        fullFmt.locale = Locale(identifier: "en_US_POSIX")
        fullFmt.dateFormat = "EEEE, d MMM yyyy"

        return (0..<14).compactMap { offset in
            guard let d = cal.date(byAdding: .day, value: offset, to: today) else { return nil }
            return StaffRotaStripDate(
                isoDate: isoFmt.string(from: d),
                dayOfWeek: dowFmt.string(from: d).uppercased(),
                dayNumber: dayFmt.string(from: d),
                monthShort: monFmt.string(from: d).uppercased(),
                fullDisplay: fullFmt.string(from: d)
            )
        }
    }

    private var selectedDayInfo: StaffRotaStripDate? {
        fourteenDays.first { $0.isoDate == selectedDateIso }
    }

    private var isSelectedDateHoliday: Bool {
        holidayDates.contains(selectedDateIso)
    }

    private var hasSelectedDateConflict: Bool {
        conflictDates.contains(selectedDateIso) ||
            (isSelectedDateHoliday && !bookings.isEmpty) ||
            bookings.contains { $0.hasHolidayConflict }
    }

    private var totalMinutes: Int {
        bookings.reduce(0) { $0 + max(15, $1.durationMinutes) }
    }

    private var totalHoursText: String {
        let hrs = Double(totalMinutes) / 60.0
        if hrs == Double(Int(hrs)) {
            return "\(Int(hrs))h"
        }
        return String(format: "%.1fh", hrs)
    }

    var body: some View {
        VStack(spacing: 0) {
            if let err = errorBanner {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.white)
                    Text(err)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button("Retry") {
                        Task { await loadRota(for: selectedDateIso) }
                    }
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(.white)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(StaffPalette.danger.opacity(0.92))
            }

            // 14-Day Horizontal Selectable Date Strip
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(fourteenDays) { day in
                            let isSelected = day.isoDate == selectedDateIso
                            let isHol = holidayDates.contains(day.isoDate)
                            let isConf = conflictDates.contains(day.isoDate)
                            let dayBookingCount = allFetchedBookings.filter { $0.dateIso == day.isoDate }.count

                            Button {
                                selectedDateIso = day.isoDate
                                Task { await loadRota(for: day.isoDate) }
                            } label: {
                                VStack(spacing: 3) {
                                    Text(day.dayOfWeek)
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(isSelected ? .white.opacity(0.9) : (isHol ? StaffTheme.amber : StaffTheme.textMuted))
                                    Text(day.dayNumber)
                                        .font(.headline.weight(.black))
                                        .foregroundStyle(isSelected ? .white : StaffTheme.ink)
                                    Text(day.monthShort)
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(isSelected ? .white.opacity(0.85) : StaffTheme.textMuted)

                                    if isConf {
                                        Circle()
                                            .fill(StaffPalette.danger)
                                            .frame(width: 6, height: 6)
                                    } else if dayBookingCount > 0 {
                                        Text("\(dayBookingCount)")
                                            .font(.system(size: 9, weight: .heavy))
                                            .foregroundStyle(isSelected ? StaffPalette.coral : .white)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(isSelected ? Color.white : StaffPalette.coral)
                                            .clipShape(Capsule())
                                    } else if isHol {
                                        Circle()
                                            .fill(StaffTheme.amber)
                                            .frame(width: 6, height: 6)
                                    } else {
                                        Spacer().frame(height: 6)
                                    }
                                }
                                .frame(width: 58, height: 78)
                                .background(
                                    isSelected ? StaffPalette.coral :
                                        (isHol ? StaffTheme.amber.opacity(0.14) : StaffTheme.surface)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14).stroke(
                                        isSelected ? StaffPalette.coral :
                                            (isConf ? StaffPalette.danger.opacity(0.75) :
                                                (isHol ? StaffTheme.amber.opacity(0.6) : StaffTheme.border)),
                                        lineWidth: 1
                                    )
                                )
                            }
                            .buttonStyle(.plain)
                            .id(day.isoDate)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
                .onAppear {
                    proxy.scrollTo(selectedDateIso, anchor: .center)
                }
            }

            // Summary Header Card
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(StaffPalette.coral.opacity(0.16))
                        .frame(width: 38, height: 38)
                    Image(systemName: "calendar.badge.clock")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffPalette.coral)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(selectedDayInfo?.fullDisplay ?? selectedDateIso)
                        .font(.caption.weight(.heavy))
                        .foregroundStyle(StaffTheme.ink)
                    Text("\(bookings.count) Booking\(bookings.count == 1 ? "" : "s") • \(totalHoursText) Scheduled")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(StaffTheme.textMuted)
                }

                Spacer()

                if hasSelectedDateConflict {
                    Label("Conflict", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .black))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(StaffPalette.danger)
                        .clipShape(Capsule())
                } else if isSelectedDateHoliday {
                    Label("Day Off", systemImage: "moon.stars.fill")
                        .font(.system(size: 10, weight: .black))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(StaffTheme.amber)
                        .clipShape(Capsule())
                }
            }
            .padding(12)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(StaffTheme.border, lineWidth: 1))
            .padding(.horizontal, 16)
            .padding(.bottom, 8)

            // Holiday / Time-Off Conflict Banner
            if hasSelectedDateConflict {
                let reason = conflictNotesByDate[selectedDateIso] ?? "This date overlaps with your scheduled Holiday / Time-Off block."
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(StaffPalette.danger)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Holiday / Time-Off Conflict")
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(StaffPalette.danger)
                        Text(reason)
                            .font(.caption2)
                            .foregroundStyle(StaffTheme.ink.opacity(0.9))
                    }
                    Spacer()
                }
                .padding(12)
                .background(StaffPalette.danger.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(StaffPalette.danger.opacity(0.5), lineWidth: 1))
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            } else if isSelectedDateHoliday {
                HStack(spacing: 10) {
                    Image(systemName: "sun.max.fill")
                        .foregroundStyle(StaffTheme.amber)
                    Text("Scheduled Holiday / Time-Off — No conflicting appointments.")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StaffTheme.amber)
                    Spacer()
                }
                .padding(11)
                .background(StaffTheme.amber.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(StaffTheme.amber.opacity(0.45), lineWidth: 1))
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }

            // Timeline Content
            if isLoading {
                Spacer()
                ProgressView().tint(StaffTheme.gold)
                Spacer()
            } else if bookings.isEmpty {
                ScrollView {
                    VStack(spacing: 12) {
                        Image(systemName: "calendar.badge.checkmark")
                            .font(.system(size: 42))
                            .foregroundStyle(StaffTheme.textMuted)
                        Text("No Bookings Scheduled")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Text("You have no appointments on \(selectedDayInfo?.fullDisplay ?? selectedDateIso). Select another day above or pull to refresh.")
                            .font(.caption)
                            .foregroundStyle(StaffTheme.textMuted)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 52)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))
                    .padding(16)
                }
                .refreshable {
                    await loadRota(for: selectedDateIso)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(bookings) { item in
                            if item.id > 0 {
                                NavigationLink(destination: StaffJobCardView(orderId: item.id, initialJob: item.rawDict)) {
                                    timelineCard(item)
                                }
                                .buttonStyle(.plain)
                            } else {
                                timelineCard(item)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                }
                .refreshable {
                    await loadRota(for: selectedDateIso)
                }
            }
        }
        .background(StaffTheme.background.ignoresSafeArea())
        .modifier(StaffRotaNavTitleModifier(embedded: embedded))
        .task {
            await loadRota(for: selectedDateIso)
        }
    }

    @ViewBuilder
    private func timelineCard(_ item: StaffRotaBookingItem) -> some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(item.hasHolidayConflict || isSelectedDateHoliday ? StaffPalette.danger : StaffPalette.coral)
                .frame(width: 5)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Label(item.timeWindow, systemImage: "clock.fill")
                        .font(.caption.weight(.heavy))
                        .foregroundStyle(StaffPalette.coral)

                    Text("• \(item.durationMinutes)m")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(StaffTheme.textMuted)

                    Spacer()

                    if item.hasHolidayConflict || isSelectedDateHoliday {
                        Label("Holiday Conflict", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 9.5, weight: .black))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(StaffPalette.danger)
                            .clipShape(Capsule())
                    }

                    StaffStatusBadge(status: item.status)
                }

                Text(item.serviceTitle)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(StaffTheme.ink)
                    .lineLimit(2)

                HStack(spacing: 12) {
                    Label(item.customerName, systemImage: "person.fill")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.ink.opacity(0.9))
                        .lineLimit(1)

                    Spacer()

                    Label(item.areaLabel, systemImage: "mappin.and.ellipse")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                        .lineLimit(1)
                }

                if item.hasHolidayConflict && !item.conflictNote.isEmpty {
                    Text(item.conflictNote)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(StaffPalette.danger)
                }

                HStack {
                    if item.id > 0 {
                        Text(item.totalAmount > 0
                             ? "ORDER #\(item.id) • AED \(String(format: "%.0f", item.totalAmount))"
                             : "ORDER #\(item.id)")
                            .font(.caption2.weight(.heavy))
                            .foregroundStyle(StaffTheme.gold)
                    }
                    Spacer()
                    if item.id > 0 {
                        HStack(spacing: 4) {
                            Text("Open Job Card")
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                        }
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(StaffPalette.coral)
                    }
                }
            }
            .padding(14)
        }
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16).stroke(
                item.hasHolidayConflict || isSelectedDateHoliday ? StaffPalette.danger.opacity(0.55) : StaffTheme.border,
                lineWidth: 1
            )
        )
    }

    // MARK: - Networking

    private func loadRota(for dateIso: String) async {
        isLoading = true
        errorBanner = nil
        defer { isLoading = false }

        var payload: [String: Any]? = nil
        let uid = StaffSessionStore.shared.userId
        do {
            payload = try await StaffAPIClient.shared.get("getRota", query: [
                "date": dateIso,
                "user_id": "\(uid)"
            ])
        } catch {
            errorBanner = (error as? StaffApiError)?.message ?? "Unable to load rota schedule right now."
        }

        guard let res = payload else {
            bookings = []
            return
        }

        let root = res.dict("data") ?? res

        // Parse holiday dates & conflict dates
        var parsedHolidays = Set<String>()
        var parsedConflicts = Set<String>()
        var notesMap: [String: String] = [:]

        for key in ["holiday_dates", "off_dates"] {
            if let strArr = (root[key] as? [String]) ?? (res[key] as? [String]) {
                for raw in strArr where !raw.isEmpty && raw.lowercased() != "null" {
                    parsedHolidays.insert(String(raw.prefix(10)))
                }
            }
        }

        for h in root.dictArray("holidays") + res.dictArray("holidays") {
            let d = String(h.string("date", fallback: h.string("start_date")).prefix(10))
            if !d.isEmpty {
                parsedHolidays.insert(d)
                let reason = h.string("reason", fallback: h.string("title"))
                if !reason.isEmpty { notesMap[d] = reason }
            }
        }

        if root.bool("is_holiday") || res.bool("is_holiday") || root.bool("is_day_off") {
            parsedHolidays.insert(dateIso)
        }
        if root.bool("has_conflict") || root.bool("holiday_conflict") || res.bool("has_conflict") || res.bool("holiday_conflict") {
            parsedConflicts.insert(dateIso)
            let msg = root.string("conflict_message", fallback: res.string("conflict_message"))
            if !msg.isEmpty { notesMap[dateIso] = msg }
        }

        for c in root.dictArray("conflicts") + res.dictArray("conflicts") + root.dictArray("holiday_conflicts") {
            let d = String(c.string("date", fallback: dateIso).prefix(10))
            parsedConflicts.insert(d)
            let msg = c.string("message", fallback: c.string("reason"))
            if !msg.isEmpty { notesMap[d] = msg }
        }

        holidayDates = parsedHolidays
        conflictDates = parsedConflicts
        conflictNotesByDate = notesMap

        // Parse appointments / upcoming bookings
        let candidateKeys = ["bookings", "appointments", "upcoming", "rota", "items", "orders", "data"]
        var rawBookings: [[String: Any]] = []
        for k in candidateKeys {
            let arr = root.dictArray(k)
            if !arr.isEmpty {
                rawBookings = arr
                break
            }
            let topArr = res.dictArray(k)
            if !topArr.isEmpty {
                rawBookings = topArr
                break
            }
        }

        let parsedList: [StaffRotaBookingItem] = rawBookings.enumerated().map { idx, item in
            let oid = item.int("id", fallback: item.int("order_id"))
            let rawDate = String(item.string("date", fallback: item.string("booking_date", fallback: dateIso)).prefix(10))
            let slotVal = item.string("time_slot_value")
            let tStart = item.string("time_start", fallback: item.string("start_time"))
            let tEnd = item.string("time_end", fallback: item.string("end_time"))
            let timeWindow: String
            if !slotVal.isEmpty {
                timeWindow = slotVal
            } else if !tStart.isEmpty && !tEnd.isEmpty {
                timeWindow = "\(tStart) - \(tEnd)"
            } else if !tStart.isEmpty {
                timeWindow = tStart
            } else {
                timeWindow = item.string("time_slot", fallback: "Scheduled")
            }

            let sortKey = tStart.isEmpty ? timeWindow : tStart
            let dur = max(15, item.int("duration_minutes", fallback: 60))
            let serviceTitle = item.string("service_name", fallback: item.string("service_title", fallback: item.string("title", fallback: "Beauty & Salon Appointment")))
            let customerName = StaffAddressBuilder.resolveCustomerName(item)
            let areaRaw = item.string("area", fallback: item.string("zone", fallback: item.string("city", fallback: "In-Salon / Home Visit")))
            let status = item.string("status", fallback: "Confirmed")
            let amount = item.double("total_amount", fallback: item.double("total", fallback: item.double("price")))
            let itemConflict = item.bool("has_conflict")
                || item.bool("holiday_conflict")
                || item.bool("is_holiday_conflict")
                || parsedHolidays.contains(rawDate)
            let conflictMsg = item.string("conflict_message", fallback: notesMap[rawDate] ?? "")

            return StaffRotaBookingItem(
                id: oid > 0 ? oid : -(idx + 1),
                dateIso: rawDate.isEmpty ? dateIso : rawDate,
                timeWindow: timeWindow,
                sortKey: sortKey,
                durationMinutes: dur,
                serviceTitle: serviceTitle,
                customerName: customerName,
                areaLabel: areaRaw.isEmpty ? "In-Salon / Home Visit" : areaRaw,
                status: status,
                totalAmount: amount,
                hasHolidayConflict: itemConflict,
                conflictNote: conflictMsg,
                rawDict: item
            )
        }

        allFetchedBookings = parsedList
        let filteredForDate = parsedList.filter { $0.dateIso == dateIso }
        bookings = filteredForDate.sorted { $0.sortKey < $1.sortKey }
    }
}

private struct StaffRotaNavTitleModifier: ViewModifier {
    let embedded: Bool
    func body(content: Content) -> some View {
        if embedded {
            content
        } else {
            content
                .navigationTitle("14-Day Staff Rota")
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}
