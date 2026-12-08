import Foundation
import SwiftUI
import Combine

// MARK: - Persisted Offline Booking Entity (Mirrors Android Room DriverBookingEntity.kt & BookingDao.kt)
struct DriverCachedBooking: Codable, Identifiable, Equatable {
    let id: Int
    var orderCode: String
    var date: String
    var timeSlot: String
    var status: String
    var driverStatus: String
    var localStatusUpdatedAt: TimeInterval?

    // Box 1: Pickup Specialist (`LOCK-162` Structured Rows + `google_map_url`)
    var staffId: Int
    var staffUserId: Int
    var staffName: String
    var staffPhone: String
    var staffAvatar: String
    var pickupAddress: String
    var pickupFlatVilla: String? = nil
    var pickupBuildingName: String? = nil
    var pickupStreet: String? = nil
    var pickupLandmark: String? = nil
    var pickupArea: String? = nil
    var pickupEmirate: String? = nil
    var pickupGoogleMapUrl: String? = nil
    var pickupLat: Double?
    var pickupLng: Double?

    // Box 2: Customer Destination (`LOCK-162` Structured Rows + `google_map_url`)
    var customerId: Int
    var customerName: String
    var customerAvatar: String
    var flatVilla: String
    var buildingName: String
    var street: String
    var landmark: String
    var area: String
    var emirate: String
    var rawAddress: String
    var completeCustomerAddress: String
    var googleMapUrl: String? = nil
    var latitude: Double?
    var longitude: Double?

    // Metadata & Proofs
    var serviceSummary: String
    var totalAmount: Double
    var paymentMethod: String
    var otpRequired: Bool
    var notes: String
    var podProofs: [String]

    var effectiveStatus: String {
        let trimmed = driverStatus.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? (status.isEmpty ? "Pending" : status) : trimmed
    }

    var normalizedStatus: String {
        effectiveStatus
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "-", with: "_")
    }

    var isLeg2ReturnActive: Bool {
        let ds = normalizedStatus
        return ds == "return_started" || ds == "return_pending" || ds == "return_assigned"
    }

    var isTerminalDropped: Bool {
        if isLeg2ReturnActive { return false }
        let terminal: Set<String> = ["dropped", "complete", "completed", "cancelled", "canceled", "delivered", "return_completed", "rejected"]
        let oNorm = status
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "-", with: "_")
        return terminal.contains(normalizedStatus) || terminal.contains(oNorm)
    }

    var isTerminalForCoordinateScrubbing: Bool {
        if isLeg2ReturnActive { return false }
        let terminal: Set<String> = ["completed", "complete", "dropped", "delivered", "return_completed", "cancelled", "canceled", "rejected"]
        let oNorm = status
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "-", with: "_")
        return terminal.contains(normalizedStatus) || terminal.contains(oNorm)
    }

    /// LOCK-14: Enforce zero customer PII and scrub coordinates after terminal completion/cancellation.
    mutating func scrubPiiAndTerminalCoordinates() {
        customerName = ""
        customerAvatar = ""
        flatVilla = ""
        buildingName = ""
        street = ""
        landmark = ""
        rawAddress = ""
        let cleanArea = DriverSlotFormatter.clean(area)
        let cleanEmirate = DriverSlotFormatter.clean(emirate)
        completeCustomerAddress = [cleanArea, cleanEmirate]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")

        if isTerminalForCoordinateScrubbing {
            latitude = nil
            longitude = nil
            googleMapUrl = nil
        }
    }

    func scrubbedForPersistence() -> DriverCachedBooking {
        var copy = self
        copy.scrubPiiAndTerminalCoordinates()
        return copy
    }

    var slotSortMinutes: Int {
        DriverBookingStore.parseSlotStartMinutes(timeSlot)
    }

    func toDriverJSON() -> DriverJSON {
        let safeZone = [DriverSlotFormatter.clean(area), DriverSlotFormatter.clean(emirate)]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
        var dict: [String: Any] = [
            "id": id,
            "order_code": orderCode,
            "date": date,
            "time_slot": timeSlot,
            "time_slot_value": timeSlot,
            "status": status,
            "driver_status": driverStatus,
            "staff_id": staffId,
            "staff_user_id": staffUserId,
            "staff_name": staffName,
            "staff_phone": staffPhone,
            "staff_avatar": staffAvatar,
            "pickup_address": pickupAddress,
            "customer_id": customerId,
            "customer_name": "",
            "customer_avatar": "",
            "flatVilla": "",
            "flat_villa": "",
            "buildingName": "",
            "building": "",
            "street": "",
            "landmark": "",
            "area_label": area,
            "area": area,
            "emirate": emirate,
            "address": safeZone,
            "raw_address": "",
            "service_summary": serviceSummary,
            "total_amount": totalAmount,
            "payment_method": paymentMethod,
            "otp_required": otpRequired,
            "notes": notes
        ]
        if !isTerminalForCoordinateScrubbing {
            if let lat = latitude { dict["latitude"] = lat }
            if let lng = longitude { dict["longitude"] = lng }
            if let gUrl = googleMapUrl, !gUrl.isEmpty { dict["google_map_url"] = gUrl }
        }
        if let pLat = pickupLat { dict["pickup_latitude"] = pLat }
        if let pLng = pickupLng { dict["pickup_longitude"] = pLng }
        if let pgUrl = pickupGoogleMapUrl, !pgUrl.isEmpty { dict["pickup_google_map_url"] = pgUrl }
        return DriverJSON(dict)
    }
}

private struct DriverBookingCacheEnvelope: Codable {
    var updatedAt: TimeInterval
    var scheduleDate: String
    var totalAppointments: Int
    var bookings: [DriverCachedBooking]
}

// MARK: - Offline Booking Cache & Dispatch Queue Store (LOCK-171)
@MainActor
final class DriverBookingStore: ObservableObject {
    static let shared = DriverBookingStore()

    @Published private(set) var bookingsById: [Int: DriverCachedBooking] = [:]
    @Published private(set) var openBroadcastJobs: [DriverJSON] = []
    @Published var activeUrgentDispatchJob: DriverJSON? = nil
    @Published var scheduleDate: String = ""
    @Published var totalAppointments: Int = 0
    @Published var isLoading: Bool = false
    @Published var lastErrorMessage: String?
    @Published var lastSyncedAt: Date?

    var broadcastJobs: [DriverJSON] {
        openBroadcastJobs
    }

    private var recentPushedDispatchJobs: [Int: (job: DriverJSON, expiresAt: TimeInterval)] = [:]
    private var dismissedUrgentBroadcastIds: Set<Int> = []
    private let cacheFileURL: URL

    init() {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        if !fm.fileExists(atPath: appSupport.path) {
            try? fm.createDirectory(at: appSupport, withIntermediateDirectories: true)
        }
        self.cacheFileURL = appSupport.appendingPathComponent("driver_bookings.json")
        loadFromDisk()
    }

    var targetDate: String {
        scheduleDate.isEmpty ? DriverSlotFormatter.todayUaeString() : scheduleDate
    }

    /// Active non-terminal trips sorted strictly by `(date ASC, slot ASC, id ASC)`.
    var activeBookings: [DriverCachedBooking] {
        let session = DriverSessionStore.shared
        let today = targetDate
        let filtered = bookingsById.values.filter { b in
            guard !b.isTerminalDropped else { return false }
            if session.dailyAppointmentsOnly && !session.isPercentageDriver {
                let d = DriverSlotFormatter.clean(b.date)
                return d.isEmpty || d == today || Self.statusRank(b.driverStatus) >= 2
            }
            return true
        }
        return filtered.sorted { a, b in
            let da = a.date.isEmpty ? "9999-99-99" : a.date
            let db = b.date.isEmpty ? "9999-99-99" : b.date
            if da != db { return da < db }
            let sa = a.slotSortMinutes
            let sb = b.slotSortMinutes
            if sa != sb { return sa < sb }
            return a.id < b.id
        }
    }

    /// Dropped/Completed trips filtered by `isPercentageDriver ? all : todayOnly`.
    var droppedBookings: [DriverCachedBooking] {
        let isPercentage = DriverSessionStore.shared.isPercentageDriver
        let today = DriverSlotFormatter.todayUaeString()
        let refDate = targetDate.isEmpty ? today : targetDate
        let filtered = bookingsById.values.filter { b in
            guard b.isTerminalDropped else { return false }
            if isPercentage {
                return true
            }
            let d = DriverSlotFormatter.clean(b.date)
            return d.isEmpty || d == today || d == refDate
        }
        return filtered.sorted { a, b in
            if a.date != b.date { return a.date > b.date }
            return a.id > b.id
        }
    }

    /// Full historical dropped list for Past Trips inspection.
    var allDroppedBookings: [DriverCachedBooking] {
        bookingsById.values
            .filter { $0.isTerminalDropped }
            .sorted { a, b in
                if a.date != b.date { return a.date > b.date }
                return a.id > b.id
            }
    }

    // MARK: - Network Sync (`/driver/orders` + `/driver/broadcast-jobs`)
    func refreshAll(refreshDuty: Bool = false) async {
        let session = DriverSessionStore.shared
        guard session.isLoggedIn else { return }

        if bookingsById.isEmpty {
            isLoading = true
        }
        lastErrorMessage = nil

        // 1. Optional bootstrap sync
        if let boot = try? await DriverApiClient.shared.get("/driver/bootstrap") {
            session.applyBootstrap(boot, refreshDuty: refreshDuty)
        }

        // 2. Primary assigned orders + LOCK-171 active-order rescue + broadcast jobs
        var incomingRawOrders: [DriverJSON] = []
        var fetchedScheduleDate = scheduleDate
        var fetchedTotal = totalAppointments
        var primarySucceeded = false
        var caughtError: String?

        do {
            let ordersRes = try await DriverApiClient.shared.get("/driver/orders")
            primarySucceeded = true
            let d = ordersRes.string("date")
            if !d.isEmpty { fetchedScheduleDate = d }
            let tc = ordersRes.int("total_count")
            if tc > 0 { fetchedTotal = tc }
            if ordersRes.raw["daily_appointments_only"] != nil {
                session.setDailyAppointmentsOnly(ordersRes.bool("daily_appointments_only", fallback: true))
            }
            if ordersRes.raw["is_percentage_driver"] != nil {
                session.isPercentageDriver = ordersRes.bool("is_percentage_driver", fallback: session.isPercentageDriver)
                session.persistProfileFields()
            }
            let arr = ordersRes.array("orders").isEmpty ? ordersRes.array("data") : ordersRes.array("orders")
            incomingRawOrders.append(contentsOf: arr)
        } catch {
            caughtError = error.localizedDescription
        }

        // Open broadcast dispatch jobs (`/driver/broadcast-jobs`)
        if let broadcastRes = try? await DriverApiClient.shared.get("/driver/broadcast-jobs") {
            var jobs = broadcastRes.array("jobs").isEmpty ? broadcastRes.array("data") : broadcastRes.array("jobs")
            let now = Date().timeIntervalSince1970
            recentPushedDispatchJobs = recentPushedDispatchJobs.filter { _, entry in entry.expiresAt > now }
            let fetchedIds = Set(jobs.map { $0.int("id", fallback: $0.int("order_id")) })
            for (jid, entry) in recentPushedDispatchJobs where !dismissedUrgentBroadcastIds.contains(jid) && !fetchedIds.contains(jid) {
                jobs.insert(entry.job, at: 0)
            }
            self.openBroadcastJobs = jobs
        }

        if primarySucceeded {
            mergeIncomingOrders(incomingRawOrders)
            self.scheduleDate = fetchedScheduleDate
            self.totalAppointments = fetchedTotal
            self.lastSyncedAt = Date()
            saveToDisk()
        } else if let caughtError {
            self.lastErrorMessage = caughtError
        }

        syncUrgentDispatchCandidate()
        self.isLoading = false
    }

    func clear() {
        bookingsById = [:]
        openBroadcastJobs = []
        activeUrgentDispatchJob = nil
        recentPushedDispatchJobs = [:]
        dismissedUrgentBroadcastIds = []
        scheduleDate = ""
        totalAppointments = 0
        isLoading = false
        lastErrorMessage = nil
        lastSyncedAt = nil
        try? FileManager.default.removeItem(at: cacheFileURL)
    }

    func syncUrgentDispatchCandidate() {
        if let current = activeUrgentDispatchJob {
            let curId = current.int("id", fallback: current.int("order_id"))
            if curId > 0 && !dismissedUrgentBroadcastIds.contains(curId) {
                let stillOpen = openBroadcastJobs.contains { $0.int("id", fallback: $0.int("order_id")) == curId }
                if stillOpen {
                    return
                }
            }
        }
        let nextCandidate = openBroadcastJobs.first { job in
            let jid = job.int("id", fallback: job.int("order_id"))
            return jid > 0 && !dismissedUrgentBroadcastIds.contains(jid)
        }
        activeUrgentDispatchJob = nextCandidate
    }

    func dismissUrgentDispatchModal(jobId: Int) {
        if jobId > 0 {
            dismissedUrgentBroadcastIds.insert(jobId)
            recentPushedDispatchJobs.removeValue(forKey: jobId)
        }
        activeUrgentDispatchJob = nil
        syncUrgentDispatchCandidate()
    }

    /// Ingests an incoming `driver_dispatch` / `broadcast_job` push payload (strictly preserving LOCK-14 Zero Customer PII).
    func ingestIncomingDispatchPush(_ payload: [String: Any]) {
        let jid = payload.int("order_id", fallback: payload.int("job_id", fallback: payload.int("shipment_id", fallback: payload.int("id"))))
        guard jid > 0 else { return }
        dismissedUrgentBroadcastIds.remove(jid)

        let rawDispatchType = payload.string(
            "dispatch_type",
            fallback: payload.string("job_type", fallback: payload.string("_job_kind", fallback: payload.string("type", fallback: payload.string("event"))))
        ).lowercased()
        let normalizedDispatchType: String = {
            if rawDispatchType.contains("shop") || rawDispatchType.contains("salon_kit") { return "shop" }
            if rawDispatchType.contains("b2b") || rawDispatchType.contains("wholesale") { return "b2b" }
            return "service"
        }()

        let cleanArea = DriverSlotFormatter.clean(payload.string("area_label", fallback: payload.string("area")))
        let cleanEmirate = DriverSlotFormatter.clean(payload.string("emirate", fallback: payload.string("city")))
        let safeZone = [cleanArea, cleanEmirate].filter { !$0.isEmpty }.joined(separator: ", ")

        var sanitized: [String: Any] = [
            "id": jid,
            "order_id": jid,
            "dispatch_type": normalizedDispatchType,
            "order_code": payload.string("order_code", fallback: payload.string("order_number", fallback: "#\(jid)")),
            "staff_name": payload.string("staff_name", fallback: payload.string("expert_name", fallback: "Salon Specialist")),
            "pickup_address": payload.string("pickup_address", fallback: payload.string("hub_address")),
            "area_label": cleanArea.isEmpty ? cleanEmirate : cleanArea,
            "area": cleanArea,
            "emirate": cleanEmirate,
            "address": safeZone,
            "time_slot": payload.string("time_slot_value", fallback: payload.string("time_slot")),
            "service_name": payload.string("service_summary", fallback: payload.string("service_name", fallback: payload.string("body")))
        ]
        if let lat = (payload["latitude"] != nil ? payload.double("latitude", fallback: .nan) : (payload["lat"] != nil ? payload.double("lat", fallback: .nan) : .nan)) as Double?,
           !lat.isNaN, lat != 0 {
            sanitized["latitude"] = lat
        }
        if let lng = (payload["longitude"] != nil ? payload.double("longitude", fallback: .nan) : (payload["lng"] != nil ? payload.double("lng", fallback: .nan) : .nan)) as Double?,
           !lng.isNaN, lng != 0 {
            sanitized["longitude"] = lng
        }
        if let pLat = (payload["pickup_latitude"] != nil ? payload.double("pickup_latitude", fallback: .nan) : (payload["pickup_lat"] != nil ? payload.double("pickup_lat", fallback: .nan) : .nan)) as Double?,
           !pLat.isNaN, pLat != 0 {
            sanitized["pickup_latitude"] = pLat
        }
        if let pLng = (payload["pickup_longitude"] != nil ? payload.double("pickup_longitude", fallback: .nan) : (payload["pickup_lng"] != nil ? payload.double("pickup_lng", fallback: .nan) : .nan)) as Double?,
           !pLng.isNaN, pLng != 0 {
            sanitized["pickup_longitude"] = pLng
        }
        let gUrl = payload.string("google_map_url", fallback: payload.string("map_url"))
        if !gUrl.isEmpty { sanitized["google_map_url"] = gUrl }
        let pgUrl = payload.string("pickup_google_map_url", fallback: payload.string("pickup_map_url"))
        if !pgUrl.isEmpty { sanitized["pickup_google_map_url"] = pgUrl }

        let jobJson = DriverJSON(sanitized)
        recentPushedDispatchJobs[jid] = (job: jobJson, expiresAt: Date().timeIntervalSince1970 + 60.0)
        openBroadcastJobs.removeAll { $0.int("id", fallback: $0.int("order_id")) == jid }
        openBroadcastJobs.insert(jobJson, at: 0)
        activeUrgentDispatchJob = jobJson
    }

    /// Accepts an urgent dispatch trip (Service, Shop, or B2B) and surfaces explicit 409 Conflict claims.
    func acceptBroadcastOrder(_ jobId: Int, dispatchType: String? = nil) async throws {
        guard jobId > 0 else { return }
        let matchedJob = openBroadcastJobs.first { $0.int("id", fallback: $0.int("order_id")) == jobId }
            ?? (activeUrgentDispatchJob?.int("id", fallback: activeUrgentDispatchJob?.int("order_id") ?? 0) == jobId ? activeUrgentDispatchJob : nil)
        let rawType: String = {
            if let dt = dispatchType, !dt.isEmpty { return dt.lowercased() }
            guard let job = matchedJob else { return "service" }
            return job.string("dispatch_type", fallback: job.string("job_type", fallback: job.string("_job_kind", fallback: job.string("type", fallback: "service")))).lowercased()
        }()

        let endpoints: [String] = {
            if rawType.contains("shop") || rawType.contains("salon_kit") {
                return [
                    "/driver/shop/jobs/\(jobId)/accept",
                    "/driver/broadcast-jobs/\(jobId)/accept"
                ]
            } else if rawType.contains("b2b") || rawType.contains("wholesale") {
                return [
                    "/driver/b2b/jobs/\(jobId)/accept",
                    "/driver/broadcast-jobs/\(jobId)/accept"
                ]
            } else {
                return [
                    "/driver/broadcast-jobs/\(jobId)/accept"
                ]
            }
        }()

        dismissedUrgentBroadcastIds.insert(jobId)
        recentPushedDispatchJobs.removeValue(forKey: jobId)
        if activeUrgentDispatchJob?.int("id", fallback: activeUrgentDispatchJob?.int("order_id") ?? 0) == jobId {
            activeUrgentDispatchJob = nil
        }

        var accepted = false
        var lastErr: Error?
        for endpoint in endpoints {
            do {
                _ = try await DriverApiClient.shared.post(endpoint)
                accepted = true
                break
            } catch {
                if case DriverApiError.message(let msg, let code) = error {
                    let lower = msg.lowercased()
                    if code == 409 || lower.contains("already") || lower.contains("taken") || lower.contains("claimed") {
                        openBroadcastJobs.removeAll { $0.int("id", fallback: $0.int("order_id")) == jobId }
                        syncUrgentDispatchCandidate()
                        await refreshAll(refreshDuty: false)
                        throw DriverApiError.message("This dispatch was just claimed by another driver", 409)
                    }
                }
                lastErr = error
            }
        }

        if !accepted, let lastErr {
            throw lastErr
        }

        openBroadcastJobs.removeAll { $0.int("id", fallback: $0.int("order_id")) == jobId }
        syncUrgentDispatchCandidate()
        await refreshAll(refreshDuty: false)
    }

    // MARK: - Optimistic Local Mutations
    func updateLocalStatus(orderId: Int, status: String) {
        guard var existing = bookingsById[orderId] else { return }
        existing.driverStatus = status
        existing.localStatusUpdatedAt = Date().timeIntervalSince1970
        existing.scrubPiiAndTerminalCoordinates()
        bookingsById[orderId] = existing
        saveToDisk()
    }

    func appendPodProof(orderId: Int, proofLabel: String) {
        guard var existing = bookingsById[orderId] else { return }
        if !existing.podProofs.contains(proofLabel) {
            existing.podProofs.append(proofLabel)
            bookingsById[orderId] = existing
            saveToDisk()
        }
    }

    // MARK: - Normalization & Stale Pending Overwrite Protection
    private func mergeIncomingOrders(_ rawList: [DriverJSON]) {
        var nextMap = bookingsById
        let now = Date().timeIntervalSince1970

        for raw in rawList {
            guard var normalized = Self.normalizeOrder(raw) else { continue }
            if let local = nextMap[normalized.id] {
                let localRank = Self.statusRank(local.driverStatus)
                let incomingRank = Self.statusRank(normalized.driverStatus)

                // LOCK-171: Protect active local driverStatus (e.g. On the Way / Arrived / Picked Up / Leg-2 Return)
                // from stale server "pending" / "assigned" overwrites!
                let isLocalLeg2Active = (localRank == 7 || localRank == 8)
                let isServerCancelledOrCompleted = isLocalLeg2Active ? (incomingRank >= 9) : (incomingRank == 6 || incomingRank >= 9)
                if !isServerCancelledOrCompleted && localRank >= 2 && incomingRank < localRank {
                    normalized.driverStatus = local.driverStatus
                    normalized.localStatusUpdatedAt = local.localStatusUpdatedAt
                } else if let localTs = local.localStatusUpdatedAt, (now - localTs) < 120, incomingRank < localRank {
                    normalized.driverStatus = local.driverStatus
                    normalized.localStatusUpdatedAt = localTs
                }

                // Preserve locally uploaded POD proof badges across refreshes
                if normalized.podProofs.isEmpty && !local.podProofs.isEmpty {
                    normalized.podProofs = local.podProofs
                }
            }
            normalized.scrubPiiAndTerminalCoordinates()
            nextMap[normalized.id] = normalized
        }

        bookingsById = nextMap
    }

    static func statusRank(_ rawStatus: String) -> Int {
        let norm = rawStatus
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "-", with: "_")
        switch norm {
        case "", "pending", "offline", "unassigned":
            return 0
        case "assigned", "accepted":
            return 1
        case "en_route", "on_the_way", "traveling", "coming":
            return 2
        case "arrived", "waiting":
            return 3
        case "picked_up":
            return 4
        case "in_progress":
            return 5
        case "dropped", "complete", "completed", "delivered":
            return 6
        case "return_pending", "return_assigned":
            return 7
        case "return_started":
            return 8
        case "return_completed":
            return 9
        case "cancelled", "canceled":
            return 10
        default:
            return 0
        }
    }

    static func normalizeOrder(_ o: DriverJSON) -> DriverCachedBooking? {
        let id = o.int("id", fallback: o.int("order_id", fallback: o.int("booking_id")))
        guard id > 0 else { return nil }

        let customer = o.object("customer") ?? o.object("client") ?? o.object("user")
        let staff = o.object("staff") ?? o.object("expert") ?? o.object("provider")
        let staffNestedUser = staff?.object("user")
        let pickupLocation = o.object("pickup_location") ?? staff?.object("location") ?? staff?.object("address_details")
        let location = o.object("location") ?? o.object("customer_location") ?? o.object("address_details")

        func pick(_ keys: [String], from sources: [DriverJSON?]) -> String {
            for src in sources {
                guard let src else { continue }
                for k in keys {
                    let v = DriverSlotFormatter.clean(src.string(k))
                    if !v.isEmpty { return v }
                }
            }
            return ""
        }

        func pickCoordinate(_ keys: [String], from sources: [DriverJSON?]) -> Double? {
            for src in sources {
                guard let src else { continue }
                for k in keys {
                    if src.raw[k] != nil {
                        let val = src.double(k, fallback: .nan)
                        if !val.isNaN && val != 0.0 {
                            return val
                        }
                    }
                }
            }
            return nil
        }

        let orderCode = pick(["order_code", "reference", "code"], from: [o])
        let date = pick(["date", "booking_date", "appointment_date", "schedule_date"], from: [o])
        let slot = pick(["time_slot_value", "time_slot", "slot"], from: [o])
        let status = pick(["status", "order_status"], from: [o])
        let driverStatus = pick(["driver_status", "dispatch_status"], from: [o])

        // Specialist / Pickup normalization
        let staffId = staff?.int("id") ?? o.int("staff_id")
        let staffUserId = staffNestedUser?.int("id") ?? staff?.int("user_id") ?? o.int("staff_user_id", fallback: staffId)
        let staffName = pick(["staff_name", "expert_name"], from: [o])
            .isEmpty ? (pick(["name", "full_name"], from: [staff, staffNestedUser]).isEmpty ? "Salon Specialist" : pick(["name", "full_name"], from: [staff, staffNestedUser]))
            : pick(["staff_name", "expert_name"], from: [o])
        let staffPhone = pick(["staff_phone", "expert_phone"], from: [o])
            .isEmpty ? pick(["phone", "mobile", "whatsapp", "number"], from: [staff, staffNestedUser])
            : pick(["staff_phone", "expert_phone"], from: [o])
        let staffAvatar = pick(["staff_avatar", "expert_avatar"], from: [o])
            .isEmpty ? pick(["avatar", "image", "photo_url"], from: [staff, staffNestedUser])
            : pick(["staff_avatar", "expert_avatar"], from: [o])
        let pickupAddr = pick(["pickup_address", "hub_address", "salon_address", "address"], from: [o, pickupLocation, staff])
        let pickupFlatVilla = pick(["pickup_flat_villa", "flat_villa", "flatVilla", "flat", "villa", "unit"], from: [pickupLocation, staff])
        let pickupBuildingName = pick(["pickup_building", "building", "building_name", "buildingName", "tower"], from: [pickupLocation, staff])
        let pickupStreet = pick(["pickup_street", "street", "street_name", "road"], from: [pickupLocation, staff])
        let pickupLandmark = pick(["pickup_landmark", "landmark", "nearby_landmark"], from: [pickupLocation, staff])
        let pickupArea = pick(["pickup_area", "area_label", "area", "district", "community"], from: [pickupLocation, staff])
        let pickupEmirate = pick(["pickup_emirate", "pickup_city", "emirate", "city"], from: [pickupLocation, staff])
        let pickupGoogleMapUrl = pick(["pickup_google_map_url", "pickup_map_url", "google_map_url", "map_url"], from: [pickupLocation, staff])
        let parsedPickupCoords = DriverGoogleMapURLParser.extractCoordinates(from: pickupGoogleMapUrl)
        let pickupLat = pickCoordinate(["pickup_latitude", "pickup_lat", "latitude", "lat"], from: [o, pickupLocation, staff]) ?? parsedPickupCoords?.lat
        let pickupLng = pickCoordinate(["pickup_longitude", "pickup_lng", "longitude", "lng"], from: [o, pickupLocation, staff]) ?? parsedPickupCoords?.lng

        // Customer / Destination normalization (LOCK-14: Zero Customer PII — time, area/zone & active lat/lng ONLY)
        let customerId = customer?.int("id") ?? o.int("customer_id", fallback: o.int("user_id"))
        let customerName = ""
        let customerAvatar = ""

        let flatVilla = ""
        let buildingName = ""
        let street = ""
        let landmark = ""
        let area = pick(["area_label", "area", "district", "community", "sublocality"], from: [o, location, customer])
        let emirate = pick(["emirate", "city", "state"], from: [o, location, customer])
        let rawAddress = ""
        let googleMapUrl = pick(["google_map_url", "map_url", "maps_url", "location_url"], from: [o, location, customer])
        let parsedDestCoords = DriverGoogleMapURLParser.extractCoordinates(from: googleMapUrl)

        let completeAddr = [area, emirate]
            .map { DriverSlotFormatter.clean($0) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")

        let lat = pickCoordinate(["latitude", "lat", "drop_latitude", "drop_lat"], from: [o, location]) ?? parsedDestCoords?.lat
        let lng = pickCoordinate(["longitude", "lng", "lon", "drop_longitude", "drop_lng"], from: [o, location]) ?? parsedDestCoords?.lng

        let serviceSummary = pick(["service_summary", "service_name", "services_label", "category_name"], from: [o])
        let totalAmount = o.double("total", fallback: o.double("amount", fallback: o.double("grand_total")))
        let paymentMethod = pick(["payment_method", "payment_type"], from: [o])
        let otpRequired = o.bool("otp_required", fallback: o.bool("requires_otp", fallback: false))
        let notes = pick(["notes", "special_instructions", "comment", "instructions"], from: [o, location])

        let booking = DriverCachedBooking(
            id: id,
            orderCode: orderCode.isEmpty ? "#\(id)" : orderCode,
            date: date,
            timeSlot: slot,
            status: status.isEmpty ? "Assigned" : status,
            driverStatus: driverStatus.isEmpty ? "Pending" : driverStatus,
            localStatusUpdatedAt: nil,
            staffId: staffId,
            staffUserId: staffUserId,
            staffName: staffName,
            staffPhone: staffPhone,
            staffAvatar: staffAvatar,
            pickupAddress: pickupAddr.isEmpty ? "Coordinate live pickup with Specialist" : pickupAddr,
            pickupFlatVilla: pickupFlatVilla.isEmpty ? nil : pickupFlatVilla,
            pickupBuildingName: pickupBuildingName.isEmpty ? nil : pickupBuildingName,
            pickupStreet: pickupStreet.isEmpty ? nil : pickupStreet,
            pickupLandmark: pickupLandmark.isEmpty ? nil : pickupLandmark,
            pickupArea: pickupArea.isEmpty ? nil : pickupArea,
            pickupEmirate: pickupEmirate.isEmpty ? nil : pickupEmirate,
            pickupGoogleMapUrl: pickupGoogleMapUrl.isEmpty ? nil : pickupGoogleMapUrl,
            pickupLat: pickupLat,
            pickupLng: pickupLng,
            customerId: customerId,
            customerName: customerName,
            customerAvatar: customerAvatar,
            flatVilla: flatVilla,
            buildingName: buildingName,
            street: street,
            landmark: landmark,
            area: area,
            emirate: emirate,
            rawAddress: rawAddress,
            completeCustomerAddress: completeAddr,
            googleMapUrl: googleMapUrl.isEmpty ? nil : googleMapUrl,
            latitude: lat,
            longitude: lng,
            serviceSummary: serviceSummary,
            totalAmount: totalAmount,
            paymentMethod: paymentMethod,
            otpRequired: otpRequired,
            notes: notes,
            podProofs: []
        )
        return booking.scrubbedForPersistence()
    }

    /// Deduplicates `Apt/Villa`, `Building`, `Street`, `Near Landmark`, `Area`, `Emirate`, and `rawAddress` segments.
    static func buildDeduplicatedAddress(
        flatVilla: String,
        building: String,
        street: String,
        landmark: String,
        area: String,
        emirate: String,
        rawAddress: String
    ) -> String {
        var segments: [String] = []
        var seenTokens: [String] = []

        func normToken(_ s: String) -> String {
            s.lowercased()
                .replacingOccurrences(of: "apt/villa", with: "")
                .replacingOccurrences(of: "building", with: "")
                .replacingOccurrences(of: "bldg", with: "")
                .replacingOccurrences(of: "street", with: "")
                .replacingOccurrences(of: "near", with: "")
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .joined()
        }

        func appendIfUnique(_ display: String, rawValue: String) {
            let trimmedVal = DriverSlotFormatter.clean(rawValue)
            guard !trimmedVal.isEmpty else { return }
            let token = normToken(trimmedVal)
            guard !token.isEmpty else { return }
            if seenTokens.contains(where: { $0 == token || ($0.count >= 5 && $0.contains(token)) }) {
                return
            }
            seenTokens.append(token)
            segments.append(display)
        }

        if !flatVilla.isEmpty {
            let lower = flatVilla.lowercased()
            let hasPrefix = lower.hasPrefix("apt") || lower.hasPrefix("villa") || lower.hasPrefix("flat") || lower.hasPrefix("unit")
            appendIfUnique(hasPrefix ? flatVilla : "Apt/Villa \(flatVilla)", rawValue: flatVilla)
        }
        if !building.isEmpty {
            let lower = building.lowercased()
            let hasWord = lower.contains("bldg") || lower.contains("building") || lower.contains("tower") || lower.contains("residence")
            appendIfUnique(hasWord ? building : "Building \(building)", rawValue: building)
        }
        if !street.isEmpty {
            let lower = street.lowercased()
            let hasWord = lower.contains("st") || lower.contains("street") || lower.contains("rd") || lower.contains("road")
            appendIfUnique(hasWord ? street : "Street \(street)", rawValue: street)
        }
        if !landmark.isEmpty {
            let lower = landmark.lowercased()
            let hasNear = lower.hasPrefix("near")
            appendIfUnique(hasNear ? landmark : "Near \(landmark)", rawValue: landmark)
        }
        if !area.isEmpty {
            appendIfUnique(area, rawValue: area)
        }
        if !emirate.isEmpty {
            appendIfUnique(emirate, rawValue: emirate)
        }
        if !rawAddress.isEmpty {
            let parts = rawAddress
                .split(separator: ",")
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            for part in parts {
                appendIfUnique(part, rawValue: part)
            }
        }

        return segments.joined(separator: ", ")
    }

    nonisolated static func parseSlotStartMinutes(_ rawSlot: String) -> Int {
        let cleaned = DriverSlotFormatter.clean(rawSlot)
        guard !cleaned.isEmpty else { return 24 * 60 }
        let firstPart = cleaned
            .replacingOccurrences(of: "--", with: "|")
            .replacingOccurrences(of: "–", with: "|")
            .replacingOccurrences(of: " - ", with: "|")
            .split(separator: "|")
            .first
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? cleaned

        let upper = firstPart.uppercased()
        let isPM = upper.contains("PM")
        let isAM = upper.contains("AM")
        let numeric = upper
            .replacingOccurrences(of: "AM", with: "")
            .replacingOccurrences(of: "PM", with: "")
            .trimmingCharacters(in: .whitespaces)

        let comps = numeric.split(separator: ":")
        guard let hRaw = comps.first, var hour = Int(hRaw) else {
            return 24 * 60
        }
        let minute = comps.count >= 2 ? (Int(comps[1].prefix(2)) ?? 0) : 0
        if isPM && hour < 12 { hour += 12 }
        if isAM && hour == 12 { hour = 0 }
        return hour * 60 + minute
    }

    // MARK: - Local JSON Persistence (`Application Support/driver_bookings.json`)
    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: cacheFileURL),
              let envelope = try? JSONDecoder().decode(DriverBookingCacheEnvelope.self, from: data) else {
            return
        }
        var map: [Int: DriverCachedBooking] = [:]
        var needsResave = false
        for b in envelope.bookings {
            let scrubbed = b.scrubbedForPersistence()
            if scrubbed != b {
                needsResave = true
            }
            map[scrubbed.id] = scrubbed
        }
        self.bookingsById = map
        self.scheduleDate = envelope.scheduleDate
        self.totalAppointments = envelope.totalAppointments
        self.lastSyncedAt = Date(timeIntervalSince1970: envelope.updatedAt)
        if needsResave {
            saveToDisk()
        }
    }

    private func saveToDisk() {
        let scrubbedBookings = bookingsById.values.map { $0.scrubbedForPersistence() }
        let envelope = DriverBookingCacheEnvelope(
            updatedAt: Date().timeIntervalSince1970,
            scheduleDate: scheduleDate,
            totalAppointments: totalAppointments,
            bookings: scrubbedBookings
        )
        if let data = try? JSONEncoder().encode(envelope) {
            try? data.write(to: cacheFileURL, options: [.atomic])
        }
    }
}
