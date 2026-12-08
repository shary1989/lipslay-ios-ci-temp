import SwiftUI
import Foundation
import CoreLocation
import AVFoundation
import PhotosUI
import CryptoKit
import UIKit

// MARK: - 1. Complete Customer Address Builder (`LOCK-162`) & Multi-App Navigation Launcher (`StaffMultiMapLauncher`)

enum StaffNavApp: String, CaseIterable, Identifiable {
    case exactPinUrl = "Exact Map Pin Link"
    case googleMaps = "Google Maps"
    case appleMaps = "Apple Maps"
    case waze = "Waze"

    var id: String { rawValue }

    var systemIcon: String {
        switch self {
        case .exactPinUrl: return "mappin.and.ellipse"
        case .appleMaps: return "map.fill"
        case .googleMaps: return "globe.europe.africa.fill"
        case .waze: return "car.circle.fill"
        }
    }
}

struct StaffLabeledAddressRow: Identifiable, Equatable {
    var id: String { label }
    let label: String
    let value: String
    let icon: String
}

enum StaffMultiMapLauncher {
    static func extractGoogleMapUrl(_ order: [String: Any]) -> String {
        let loc = order.dict("location")
            ?? order.dict("address_object")
            ?? order.dict("customer_address_detail")
            ?? order.dict("shipping_address")
            ?? [:]
        let keys = ["google_map_url", "google_maps_url", "map_url", "pin_url", "location_url"]
        for k in keys {
            let fromLoc = loc.string(k).trimmingCharacters(in: .whitespacesAndNewlines)
            if fromLoc.lowercased().hasPrefix("http") { return fromLoc }
            let fromOrder = order.string(k).trimmingCharacters(in: .whitespacesAndNewlines)
            if fromOrder.lowercased().hasPrefix("http") { return fromOrder }
        }
        return ""
    }

    static func availableApps(for order: [String: Any]) -> [StaffNavApp] {
        if !extractGoogleMapUrl(order).isEmpty {
            return [.exactPinUrl, .googleMaps, .appleMaps, .waze]
        }
        return [.googleMaps, .appleMaps, .waze]
    }

    @MainActor
    static func launch(app: StaffNavApp, order: [String: Any]) {
        let pinUrlStr = extractGoogleMapUrl(order)
        switch app {
        case .exactPinUrl:
            if let pinURL = URL(string: pinUrlStr), !pinUrlStr.isEmpty {
                UIApplication.shared.open(pinURL)
            } else {
                StaffAddressBuilder.openGoogleMaps(order)
            }
        case .appleMaps:
            StaffAddressBuilder.openAppleMaps(order)
        case .googleMaps:
            if StaffAddressBuilder.extractCoordinates(order) == nil,
               !pinUrlStr.isEmpty,
               let pinURL = URL(string: pinUrlStr) {
                UIApplication.shared.open(pinURL)
            } else {
                StaffAddressBuilder.openGoogleMaps(order)
            }
        case .waze:
            StaffAddressBuilder.openWaze(order)
        }
    }
}

enum StaffAddressBuilder {
    static func resolveCustomerName(_ order: [String: Any]) -> String {
        let loc = order.dict("location") ?? order.dict("address_object") ?? order.dict("customer_location")
        let customer = order.dict("customer") ?? order.dict("user") ?? order.dict("client")

        let candidates: [String] = [
            order.string("customer_name"),
            order.string("customerName"),
            order.string("client_name"),
            customer?.string("name") ?? "",
            customer?.string("full_name") ?? "",
            loc?.string("contact_name") ?? "",
            loc?.string("recipient_name") ?? "",
            order.string("name")
        ]

        for raw in candidates {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty,
               trimmed.lowercased() != "null",
               trimmed.lowercased() != "nil",
               trimmed.lowercased() != "unknown" {
                return trimmed
            }
        }
        return "Client"
    }

    /// `LOCK-162`: Structured Multi-Line Labeled Address (`Flat/Villa`, `Building/Tower`, `Street`, `Landmark`, `Area/District`, `City`)
    static func buildLabeledAddressRows(_ order: [String: Any]) -> [StaffLabeledAddressRow] {
        let loc = order.dict("location")
            ?? order.dict("address_object")
            ?? order.dict("customer_address_detail")
            ?? order.dict("shipping_address")
            ?? [:]

        func pickRaw(_ keys: [String]) -> String {
            for k in keys {
                let fromLoc = loc.string(k).trimmingCharacters(in: .whitespacesAndNewlines)
                if !fromLoc.isEmpty { return fromLoc }
                let fromTop = order.string(k).trimmingCharacters(in: .whitespacesAndNewlines)
                if !fromTop.isEmpty { return fromTop }
            }
            return ""
        }

        var flatVilla = pickRaw(["flat_villa", "flatVilla", "flat_no", "villa_no", "apartment", "unit", "unit_number", "house_no"])
        let floor = pickRaw(["floor", "floor_no"])
        if !floor.isEmpty {
            flatVilla = flatVilla.isEmpty ? "Floor \(floor)" : "\(flatVilla), Floor \(floor)"
        }
        let building = pickRaw(["building_name", "buildingName", "building", "tower", "residence"])
        let street = pickRaw(["street", "street_name", "streetName", "road"])
        let landmark = pickRaw(["landmark", "nearby", "directions", "address_notes"])
        let areaRaw = pickRaw(["area_label", "areaLabel", "area", "zone", "zone_name", "community", "neighborhood"])
        let districtRaw = pickRaw(["district", "sub_locality", "sector"])
        let areaDistrict = [areaRaw, districtRaw]
            .filter { !$0.isEmpty }
            .joined(separator: areaRaw.lowercased() == districtRaw.lowercased() ? "" : ", ")
        let city = pickRaw(["city", "emirate", "state"])
        let fallbackFull = pickRaw(["full_address", "fullAddress", "customer_address", "customerAddress", "address", "formatted_address", "location_text"])

        var rows: [StaffLabeledAddressRow] = []
        if !flatVilla.isEmpty {
            rows.append(StaffLabeledAddressRow(label: "Flat / Villa", value: flatVilla, icon: "door.left.hand.closed"))
        }
        if !building.isEmpty {
            rows.append(StaffLabeledAddressRow(label: "Building / Tower", value: building, icon: "building.2.fill"))
        }
        if !street.isEmpty {
            rows.append(StaffLabeledAddressRow(label: "Street", value: street, icon: "road.lanes"))
        }
        if !landmark.isEmpty {
            rows.append(StaffLabeledAddressRow(label: "Landmark", value: landmark, icon: "flag.fill"))
        }
        if !areaDistrict.isEmpty {
            rows.append(StaffLabeledAddressRow(label: "Area / District", value: areaDistrict, icon: "map.fill"))
        }
        if !city.isEmpty {
            rows.append(StaffLabeledAddressRow(label: "City / Emirate", value: city, icon: "mappin.circle.fill"))
        }
        if rows.isEmpty {
            rows.append(StaffLabeledAddressRow(
                label: "Service Address",
                value: fallbackFull.isEmpty ? "Dubai, UAE" : fallbackFull,
                icon: "mappin.and.ellipse"
            ))
        }
        return rows
    }

    static func buildFullCustomerAddress(_ order: [String: Any]) -> String {
        let loc = order.dict("location")
            ?? order.dict("address_object")
            ?? order.dict("customer_address_detail")
            ?? order.dict("shipping_address")
            ?? [:]

        func pick(_ keys: [String], prefixIfBareUnit: String? = nil) -> String {
            for k in keys {
                let fromLoc = loc.string(k).trimmingCharacters(in: .whitespacesAndNewlines)
                if !fromLoc.isEmpty {
                    return formatUnitIfNeeded(fromLoc, prefix: prefixIfBareUnit)
                }
                let fromTop = order.string(k).trimmingCharacters(in: .whitespacesAndNewlines)
                if !fromTop.isEmpty {
                    return formatUnitIfNeeded(fromTop, prefix: prefixIfBareUnit)
                }
            }
            return ""
        }

        func formatUnitIfNeeded(_ value: String, prefix: String?) -> String {
            guard let prefix, !value.isEmpty else { return value }
            let lower = value.lowercased()
            let unitKeywords = ["flat", "villa", "apt", "apartment", "unit", "suite", "room", "office", "house", "#"]
            if unitKeywords.contains(where: { lower.contains($0) }) {
                return value
            }
            return "\(prefix) \(value)"
        }

        let flatVilla = pick(["flat_villa", "flatVilla", "flat_no", "villa_no", "apartment", "unit", "unit_number", "house_no"], prefixIfBareUnit: "Flat/Villa")
        let floor = pick(["floor", "floor_no"], prefixIfBareUnit: "Floor")
        let building = pick(["building_name", "buildingName", "building", "tower", "residence"])
        let street = pick(["street", "street_name", "streetName", "road"])
        let landmark = pick(["landmark", "nearby", "directions", "address_notes"])
        let fullAddr = pick(["full_address", "fullAddress", "customer_address", "customerAddress", "address", "formatted_address", "location_text"])
        let area = pick(["area_label", "areaLabel", "area", "zone", "zone_name", "community", "neighborhood"])
        let district = pick(["district", "sub_locality", "sector"])
        let city = pick(["city", "emirate", "state"])

        let orderedCandidates = [
            flatVilla,
            floor,
            building,
            street,
            landmark.isEmpty ? "" : (landmark.lowercased().contains("near") || landmark.lowercased().contains("landmark") ? landmark : "Near \(landmark)"),
            fullAddr,
            area,
            district,
            city
        ]

        var parts: [String] = []
        for candidate in orderedCandidates {
            let subSegments = candidate
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && $0.lowercased() != "null" && $0.lowercased() != "nil" }

            for seg in subSegments {
                let normSeg = normalizeToken(seg)
                guard !normSeg.isEmpty else { continue }

                let alreadyCovered = parts.contains { existing in
                    let normExisting = normalizeToken(existing)
                    return normExisting == normSeg
                        || normExisting.contains(normSeg)
                }
                if alreadyCovered { continue }

                if let subsumedIdx = parts.firstIndex(where: { existing in
                    let normExisting = normalizeToken(existing)
                    return normSeg.contains(normExisting) && normSeg.count > normExisting.count
                }) {
                    parts[subsumedIdx] = seg
                } else {
                    parts.append(seg)
                }
            }
        }

        if parts.isEmpty {
            return "Dubai, UAE"
        }
        return parts.joined(separator: ", ")
    }

    private static func normalizeToken(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: ".", with: "")
            .replacingOccurrences(of: "-", with: " ")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static func extractCoordinates(_ order: [String: Any]) -> (lat: Double, lng: Double)? {
        let loc = order.dict("location") ?? order.dict("address_object") ?? [:]
        let latCandidates = [
            loc.double("lat"), loc.double("latitude"),
            order.double("customer_lat"), order.double("lat"), order.double("latitude"), order.double("dest_lat")
        ]
        let lngCandidates = [
            loc.double("lng"), loc.double("lon"), loc.double("longitude"),
            order.double("customer_lng"), order.double("lng"), order.double("lon"), order.double("longitude"), order.double("dest_lng")
        ]

        if let lat = latCandidates.first(where: { abs($0) > 0.001 && abs($0) <= 90 }),
           let lng = lngCandidates.first(where: { abs($0) > 0.001 && abs($0) <= 180 }) {
            return (lat, lng)
        }
        return nil
    }

    @MainActor
    static func openNavigation(app: StaffNavApp, order: [String: Any]) {
        StaffMultiMapLauncher.launch(app: app, order: order)
    }

    @MainActor
    static func openAppleMaps(_ order: [String: Any]) {
        let fullAddress = buildFullCustomerAddress(order)
        let encoded = fullAddress.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        if let coords = extractCoordinates(order),
           let url = URL(string: "https://maps.apple.com/?daddr=\(coords.lat),\(coords.lng)&dirflg=d") {
            UIApplication.shared.open(url)
        } else if let url = URL(string: "https://maps.apple.com/?daddr=\(encoded)&dirflg=d") {
            UIApplication.shared.open(url)
        }
    }

    @MainActor
    static func openGoogleMaps(_ order: [String: Any]) {
        let pinUrl = StaffMultiMapLauncher.extractGoogleMapUrl(order)
        if extractCoordinates(order) == nil, !pinUrl.isEmpty, let directURL = URL(string: pinUrl) {
            UIApplication.shared.open(directURL)
            return
        }
        let fullAddress = buildFullCustomerAddress(order)
        let encoded = fullAddress.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let destParam: String
        if let coords = extractCoordinates(order) {
            destParam = "\(coords.lat),\(coords.lng)"
        } else {
            destParam = encoded
        }
        if let nativeURL = URL(string: "comgooglemaps://?daddr=\(destParam)&directionsmode=driving"),
           UIApplication.shared.canOpenURL(nativeURL) {
            UIApplication.shared.open(nativeURL)
            return
        }
        if let webURL = URL(string: "https://www.google.com/maps/dir/?api=1&destination=\(destParam)&travelmode=driving") {
            UIApplication.shared.open(webURL)
        }
    }

    @MainActor
    static func openWaze(_ order: [String: Any]) {
        let fullAddress = buildFullCustomerAddress(order)
        let encoded = fullAddress.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        if let coords = extractCoordinates(order) {
            if let nativeURL = URL(string: "waze://?ll=\(coords.lat),\(coords.lng)&navigate=yes"),
               UIApplication.shared.canOpenURL(nativeURL) {
                UIApplication.shared.open(nativeURL)
                return
            }
            if let webURL = URL(string: "https://waze.com/ul?ll=\(coords.lat),\(coords.lng)&navigate=yes") {
                UIApplication.shared.open(webURL)
                return
            }
        }
        if let nativeQuery = URL(string: "waze://?q=\(encoded)&navigate=yes"),
           UIApplication.shared.canOpenURL(nativeQuery) {
            UIApplication.shared.open(nativeQuery)
            return
        }
        if let webQuery = URL(string: "https://waze.com/ul?q=\(encoded)&navigate=yes") {
            UIApplication.shared.open(webQuery)
        }
    }
}

// MARK: - 2. Duty / Transit-Gated Live GPS Tracker (`StaffLocationTracker`)

final class StaffLocationTracker: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = StaffLocationTracker()

    @Published private(set) var isTracking: Bool = false
    @Published private(set) var isDutyActive: Bool = false
    @Published private(set) var activeTransitOrderId: Int? = nil
    @Published private(set) var lastLatitude: Double = 0
    @Published private(set) var lastLongitude: Double = 0
    @Published private(set) var lastAccuracy: Double = 0
    @Published private(set) var lastSyncedAtText: String = ""
    @Published private(set) var authorizationStatus: CLAuthorizationStatus = .notDetermined
    @Published private(set) var haltedByAuthError: Bool = false

    private let manager = CLLocationManager()
    private var heartbeatTimer: Timer?
    private var latestLocation: CLLocation?
    private var lastPostedAt: Date = .distantPast
    private var consecutive401Count: Int = 0
    private var isPostingInFlight: Bool = false
    private let postIntervalSeconds: TimeInterval = 6.0

    override private init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = 8
        manager.pausesLocationUpdatesAutomatically = false
        authorizationStatus = manager.authorizationStatus
        if let bgModes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String],
           bgModes.contains("location") {
            manager.allowsBackgroundLocationUpdates = true
            manager.showsBackgroundLocationIndicator = true
        }
    }

    var shouldRunLiveGPS: Bool {
        guard StaffSessionStore.shared.isLoggedIn, !haltedByAuthError else { return false }
        return isDutyActive || (activeTransitOrderId != nil)
    }

    var isTrackingActive: Bool {
        isTracking
    }

    func requestPermissionsIfNeeded(always: Bool = false) {
        requestLocationPermission(always: always)
    }

    @MainActor
    func setDutyStatus(isOnlineOrOnShift: Bool) {
        setDutyState(isOnlineOrClockedIn: isOnlineOrOnShift)
    }

    @MainActor
    func syncActiveOrders(_ orders: [[String: Any]]) {
        syncOrdersForTransit(orders)
    }

    @MainActor
    func startTransit(orderId: Int) {
        setActiveTransitOrder(orderId: orderId)
    }

    @MainActor
    func endTransit(orderId: Int? = nil) {
        if let oid = orderId, let active = activeTransitOrderId, active != oid {
            return
        }
        setActiveTransitOrder(orderId: nil)
    }

    func requestLocationPermission(always: Bool = false) {
        let status = manager.authorizationStatus
        authorizationStatus = status
        if status == .notDetermined {
            if always {
                manager.requestAlwaysAuthorization()
            } else {
                manager.requestWhenInUseAuthorization()
            }
        } else if always && status == .authorizedWhenInUse {
            manager.requestAlwaysAuthorization()
        }
    }

    @MainActor
    func setDutyState(isOnlineOrClockedIn: Bool) {
        if isOnlineOrClockedIn && haltedByAuthError {
            consecutive401Count = 0
            haltedByAuthError = false
        }
        isDutyActive = isOnlineOrClockedIn
        reevaluateTrackingState()
    }

    @MainActor
    func setActiveTransitOrder(orderId: Int?) {
        if orderId != nil && haltedByAuthError {
            consecutive401Count = 0
            haltedByAuthError = false
        }
        activeTransitOrderId = (orderId ?? 0) > 0 ? orderId : nil
        reevaluateTrackingState()
    }

    @MainActor
    func syncOrdersForTransit(_ orders: [[String: Any]]) {
        let transitKeywords = ["on the way", "on_the_way", "en_route", "enroute", "arrived", "in progress", "in_progress", "inprogress", "started"]
        if let transitJob = orders.first(where: { job in
            let st = job.string("status").lowercased()
            return transitKeywords.contains(where: { st.contains($0) })
        }) {
            let oid = transitJob.int("id") > 0 ? transitJob.int("id") : transitJob.int("order_id")
            setActiveTransitOrder(orderId: oid > 0 ? oid : nil)
        } else {
            setActiveTransitOrder(orderId: nil)
        }
    }

    @MainActor
    func stopAllTracking() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        manager.stopUpdatingLocation()
        manager.stopUpdatingHeading()
        isTracking = false
    }

    @MainActor
    func reevaluateTrackingState() {
        guard shouldRunLiveGPS else {
            stopAllTracking()
            return
        }
        requestLocationPermission(always: activeTransitOrderId != nil)
        if !isTracking {
            manager.startUpdatingLocation()
            if CLLocationManager.headingAvailable() {
                manager.startUpdatingHeading()
            }
            isTracking = true
            startHeartbeatLoop()
        }
    }

    @MainActor
    private func startHeartbeatLoop() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: postIntervalSeconds, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { await self.tickPostLocationIfNeeded(force: true) }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let newStatus = manager.authorizationStatus
        Task { @MainActor in
            self.authorizationStatus = newStatus
            if newStatus == .authorizedAlways || newStatus == .authorizedWhenInUse {
                self.reevaluateTrackingState()
            } else if newStatus == .denied || newStatus == .restricted {
                self.stopAllTracking()
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last, loc.horizontalAccuracy >= 0 else { return }
        latestLocation = loc
        Task { @MainActor in
            self.lastLatitude = loc.coordinate.latitude
            self.lastLongitude = loc.coordinate.longitude
            self.lastAccuracy = loc.horizontalAccuracy
        }
        Task {
            await tickPostLocationIfNeeded(force: false)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Ignore transient CoreLocation kCLErrorLocationUnknown
    }

    private func tickPostLocationIfNeeded(force: Bool) async {
        let canPost = await MainActor.run { self.shouldRunLiveGPS }
        guard canPost else {
            await MainActor.run { self.stopAllTracking() }
            return
        }
        guard let loc = latestLocation else { return }
        let now = Date()
        if !force && now.timeIntervalSince(lastPostedAt) < postIntervalSeconds {
            return
        }
        guard !isPostingInFlight else { return }
        isPostingInFlight = true
        defer { isPostingInFlight = false }
        lastPostedAt = now

        let lat = loc.coordinate.latitude
        let lng = loc.coordinate.longitude
        let acc = max(0, loc.horizontalAccuracy)
        let spd = max(0, loc.speed)
        let hdg = loc.course >= 0 ? loc.course : 0
        let iso = ISO8601DateFormatter().string(from: loc.timestamp)
        let transitOid = await MainActor.run { self.activeTransitOrderId }

        var payload: [String: Any] = [
            "lat": lat,
            "lng": lng,
            "latitude": lat,
            "longitude": lng,
            "accuracy": acc,
            "speed": spd,
            "heading": hdg,
            "timestamp": iso,
            "unix_ts": Int(loc.timestamp.timeIntervalSince1970),
            "role": "staff"
        ]
        if let oid = transitOid, oid > 0 {
            payload["order_id"] = oid
        }

        do {
            _ = try await StaffApiClient.shared.post("/tracking/update", payload)
            consecutive401Count = 0
            let df = DateFormatter()
            df.dateFormat = "HH:mm:ss"
            let stamp = df.string(from: Date())
            await MainActor.run {
                self.lastSyncedAtText = stamp
            }
        } catch let err as StaffApiError {
            if err.code == 401 {
                consecutive401Count += 1
                if consecutive401Count >= 2 {
                    await MainActor.run {
                        self.haltedByAuthError = true
                        self.stopAllTracking()
                    }
                }
            }
        } catch {
            // Network blip — retry automatically on next 6s tick
        }
    }
}

// MARK: - 3. Disk Video Cache & 720p MP4 Transcoder (`StaffVideoCacheManager` & `StaffVideoTranscoder`)

enum StaffVideoTranscoder {
    static let maxUploadBytes: Int = 80 * 1024 * 1024 // 80 MB guard

    static func transcodeTo720pMP4(sourceURL: URL) async throws -> (mp4URL: URL, data: Data, thumbnailData: Data?) {
        let asset = AVURLAsset(url: sourceURL)
        let presets = AVAssetExportSession.exportPresets(compatibleWith: asset)
        let chosenPreset = presets.contains(AVAssetExportPreset1280x720)
            ? AVAssetExportPreset1280x720
            : (presets.contains(AVAssetExportPresetMediumQuality) ? AVAssetExportPresetMediumQuality : AVAssetExportPresetPassthrough)

        guard let exportSession = AVAssetExportSession(asset: asset, presetName: chosenPreset) else {
            throw StaffApiError(message: "Unable to initialize video transcoder.", code: 500)
        }

        let outURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("lipslay_720p_\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: outURL)

        exportSession.outputURL = outURL
        exportSession.outputFileType = exportSession.supportedFileTypes.contains(.mp4)
            ? .mp4
            : (exportSession.supportedFileTypes.first ?? .mp4)
        exportSession.shouldOptimizeForNetworkUse = true

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            exportSession.exportAsynchronously {
                switch exportSession.status {
                case .completed:
                    cont.resume()
                case .cancelled:
                    cont.resume(throwing: StaffApiError(message: "Video processing was cancelled.", code: 499))
                default:
                    let reason = exportSession.error?.localizedDescription ?? "Failed to encode MP4 video."
                    cont.resume(throwing: StaffApiError(message: reason, code: 500))
                }
            }
        }

        let vals = try? outURL.resourceValues(forKeys: [.fileSizeKey])
        let byteSize = vals?.fileSize ?? 0
        if byteSize <= 0 {
            try? FileManager.default.removeItem(at: outURL)
            throw StaffApiError(message: "Recorded video file was empty.", code: 400)
        }
        if byteSize > maxUploadBytes {
            try? FileManager.default.removeItem(at: outURL)
            throw StaffApiError(message: "Video exceeds the 80 MB maximum size limit (\(byteSize / (1024 * 1024)) MB). Please record or choose a shorter clip.", code: 413)
        }

        let data = try Data(contentsOf: outURL)
        let thumb = StaffVideoCacheManager.generateVideoThumbnail(url: outURL)
        return (outURL, data, thumb)
    }

    static func transcodeDataTo720pMP4(rawData: Data, sourceExtension: String = "mov") async throws -> (data: Data, thumbnailData: Data?) {
        let tempIn = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("lipslay_pick_\(UUID().uuidString).\(sourceExtension)")
        try rawData.write(to: tempIn, options: .atomic)
        defer { try? FileManager.default.removeItem(at: tempIn) }

        let result = try await transcodeTo720pMP4(sourceURL: tempIn)
        try? FileManager.default.removeItem(at: result.mp4URL)
        return (result.data, result.thumbnailData)
    }
}

final class StaffVideoCacheManager {
    static let shared = StaffVideoCacheManager()

    private let fileManager = FileManager.default
    private let cacheDir: URL
    private let lock = NSLock()
    private var inFlightDownloads: Set<String> = []
    private let maxCacheBytes: Int64 = 350 * 1024 * 1024 // 350 MB cap

    private init() {
        let base = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        cacheDir = base.appendingPathComponent("StaffReelsCache", isDirectory: true)
        if !fileManager.fileExists(atPath: cacheDir.path) {
            try? fileManager.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        }
    }

    private func hashedFileName(for rawUrl: String) -> String {
        let resolved = StaffMediaURL.resolve(rawUrl)
        let digest = SHA256.hash(data: Data(resolved.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        let ext = URL(string: resolved)?.pathExtension.lowercased() ?? "mp4"
        let cleanExt = ["mp4", "mov", "m4v"].contains(ext) ? ext : "mp4"
        return "\(hex).\(cleanExt)"
    }

    func cachedFileURL(for remoteURLString: String) -> URL? {
        let resolved = StaffMediaURL.resolve(remoteURLString)
        guard !resolved.isEmpty else { return nil }
        if resolved.lowercased().hasSuffix(".m3u8") {
            return URL(string: resolved)
        }
        let target = cacheDir.appendingPathComponent(hashedFileName(for: resolved))
        if fileManager.fileExists(atPath: target.path),
           let attrs = try? fileManager.attributesOfItem(atPath: target.path),
           let size = attrs[.size] as? NSNumber,
           size.int64Value > 1024 {
            return target
        }
        return nil
    }

    func resolvePlaybackURL(for remoteURLString: String) async -> URL? {
        let resolved = StaffMediaURL.resolve(remoteURLString)
        guard !resolved.isEmpty, let remoteURL = URL(string: resolved) else { return nil }
        if let local = cachedFileURL(for: resolved) {
            return local
        }
        if !resolved.lowercased().hasSuffix(".m3u8") {
            Task.detached(priority: .utility) {
                _ = await StaffVideoCacheManager.shared.downloadAndCache(remoteURLString: resolved)
            }
        }
        return remoteURL
    }

    func prefetch(urls: [String]) {
        for raw in urls.prefix(3) {
            let resolved = StaffMediaURL.resolve(raw)
            guard !resolved.isEmpty, cachedFileURL(for: resolved) == nil else { continue }
            Task.detached(priority: .background) {
                _ = await StaffVideoCacheManager.shared.downloadAndCache(remoteURLString: resolved)
            }
        }
    }

    private func beginInFlightDownload(_ key: String) -> Bool {
        lock.withLock {
            if inFlightDownloads.contains(key) { return false }
            inFlightDownloads.insert(key)
            return true
        }
    }

    private func endInFlightDownload(_ key: String) {
        lock.withLock {
            inFlightDownloads.remove(key)
        }
    }

    func downloadAndCache(remoteURLString: String) async -> URL? {
        let resolved = StaffMediaURL.resolve(remoteURLString)
        guard !resolved.isEmpty,
              !resolved.lowercased().hasSuffix(".m3u8"),
              let remoteURL = URL(string: resolved) else {
            return nil
        }
        if let existing = cachedFileURL(for: resolved) {
            return existing
        }

        guard beginInFlightDownload(resolved) else { return nil }
        defer { endInFlightDownload(resolved) }

        do {
            let (tempURL, response) = try await URLSession.shared.download(from: remoteURL)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 200
            guard (200..<300).contains(code) else { return nil }
            let dest = cacheDir.appendingPathComponent(hashedFileName(for: resolved))
            if fileManager.fileExists(atPath: dest.path) {
                try? fileManager.removeItem(at: dest)
            }
            try fileManager.moveItem(at: tempURL, to: dest)
            pruneIfNeeded()
            return dest
        } catch {
            return nil
        }
    }

    private func pruneIfNeeded() {
        guard let files = try? fileManager.contentsOfDirectory(
            at: cacheDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: .skipsHiddenFiles
        ) else { return }

        var total: Int64 = 0
        var entries: [(url: URL, size: Int64, date: Date)] = []
        for url in files {
            let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let sz = Int64(vals?.fileSize ?? 0)
            let dt = vals?.contentModificationDate ?? .distantPast
            total += sz
            entries.append((url, sz, dt))
        }
        guard total > maxCacheBytes else { return }
        let sorted = entries.sorted { $0.date < $1.date }
        for item in sorted {
            try? fileManager.removeItem(at: item.url)
            total -= item.size
            if total <= (maxCacheBytes * 3 / 4) { break }
        }
    }

    static func generateVideoThumbnail(url: URL) -> Data? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 720, height: 1280)
        let time = CMTime(seconds: 0.25, preferredTimescale: 600)
        if let cgImg = try? generator.copyCGImage(at: time, actualTime: nil) {
            return UIImage(cgImage: cgImg).jpegData(compressionQuality: 0.82)
        }
        return nil
    }

    static func generateVideoThumbnail(data: Data) -> Data? {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("thumb_probe_\(UUID().uuidString).mp4")
        do {
            try data.write(to: tmp, options: .atomic)
            defer { try? FileManager.default.removeItem(at: tmp) }
            return generateVideoThumbnail(url: tmp)
        } catch {
            return nil
        }
    }
}

// MARK: - 4. Native Pro Camera Studio (`0.5x`, `1x`, `2x`, `3x` Zoom, Torch/Ring-Light, `.mov` -> 720p `.mp4` Transcode)

enum StaffCameraStudioMode: String {
    case photoAndVideo
    case photoOnly
    case videoOnly
}

struct StaffCapturedMedia: Identifiable {
    let id = UUID()
    let data: Data
    let mimeType: String
    let fileName: String
    let isVideo: Bool
    let thumbnailData: Data?
    var isViewOnce: Bool = false
}

final class StaffCameraSessionController: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate, AVCaptureFileOutputRecordingDelegate {
    let session = AVCaptureSession()

    @Published var isSessionRunning = false
    @Published var cameraUnavailable = false
    @Published var isFrontCamera = false
    @Published var isTorchActive = false
    @Published var isRingLightEnabled = false
    @Published var isRecordingVideo = false
    @Published var recordingSeconds = 0
    @Published var selectedZoomLabel: Double = 1.0
    @Published var availableZoomPresets: [Double] = [0.5, 1.0, 2.0, 3.0]
    @Published var errorBanner: String?

    private let sessionQueue = DispatchQueue(label: "com.lipslay.staff.camera.queue")
    private var videoDeviceInput: AVCaptureDeviceInput?
    private var audioDeviceInput: AVCaptureDeviceInput?
    private let photoOutput = AVCapturePhotoOutput()
    private let movieOutput = AVCaptureMovieFileOutput()
    private var baseOneXFactor: CGFloat = 1.0
    private var recordingTimer: Timer?

    private var onPhotoCompletion: ((Data?) -> Void)?
    private var onVideoCompletion: ((URL?) -> Void)?

    func configureAndStart(includeAudio: Bool = true) {
        let camStatus = AVCaptureDevice.authorizationStatus(for: .video)
        if camStatus == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                if granted {
                    if includeAudio {
                        AVCaptureDevice.requestAccess(for: .audio) { _ in
                            self?.setupSession(includeAudio: includeAudio)
                        }
                    } else {
                        self?.setupSession(includeAudio: false)
                    }
                } else {
                    DispatchQueue.main.async { self?.cameraUnavailable = true }
                }
            }
        } else if camStatus == .authorized {
            if includeAudio && AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                    self?.setupSession(includeAudio: includeAudio)
                }
            } else {
                setupSession(includeAudio: includeAudio)
            }
        } else {
            DispatchQueue.main.async { self.cameraUnavailable = true }
        }
    }

    func stop() {
        recordingTimer?.invalidate()
        recordingTimer = nil
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.movieOutput.isRecording {
                self.movieOutput.stopRecording()
            }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            DispatchQueue.main.async {
                self.isSessionRunning = false
            }
        }
    }

    private func bestCameraDevice(position: AVCaptureDevice.Position, preferUltraWideDiscrete: Bool = false) -> AVCaptureDevice? {
        if position == .back {
            if preferUltraWideDiscrete,
               let uw = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) {
                return uw
            }
            let preferredTypes: [AVCaptureDevice.DeviceType] = [
                .builtInTripleCamera,
                .builtInDualWideCamera,
                .builtInDualCamera,
                .builtInWideAngleCamera
            ]
            let discovery = AVCaptureDevice.DiscoverySession(
                deviceTypes: preferredTypes,
                mediaType: .video,
                position: .back
            )
            if let device = discovery.devices.first {
                return device
            }
        }
        return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
    }

    private func setupSession(includeAudio: Bool) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            self.session.sessionPreset = .high

            for input in self.session.inputs {
                self.session.removeInput(input)
            }

            let targetPosition: AVCaptureDevice.Position = self.isFrontCamera ? .front : .back
            guard let camDevice = self.bestCameraDevice(position: targetPosition),
                  let camInput = try? AVCaptureDeviceInput(device: camDevice),
                  self.session.canAddInput(camInput) else {
                self.session.commitConfiguration()
                DispatchQueue.main.async {
                    self.cameraUnavailable = true
                }
                return
            }

            self.session.addInput(camInput)
            self.videoDeviceInput = camInput
            self.computeZoomCalibration(for: camDevice, isFront: self.isFrontCamera)

            if includeAudio,
               let mic = AVCaptureDevice.default(for: .audio),
               let micInput = try? AVCaptureDeviceInput(device: mic),
               self.session.canAddInput(micInput) {
                self.session.addInput(micInput)
                self.audioDeviceInput = micInput
            }

            if self.session.canAddOutput(self.photoOutput) {
                self.session.addOutput(self.photoOutput)
            }
            if self.session.canAddOutput(self.movieOutput) {
                self.session.addOutput(self.movieOutput)
            }

            self.session.commitConfiguration()
            self.applyUserZoom(1.0, animated: false)
            self.session.startRunning()

            DispatchQueue.main.async {
                self.cameraUnavailable = false
                self.isSessionRunning = self.session.isRunning
            }
        }
    }

    private func computeZoomCalibration(for device: AVCaptureDevice, isFront: Bool) {
        var factorFor1x: CGFloat = 1.0
        if !isFront && device.constituentDevices.count > 1 {
            let hasUltraWide = device.constituentDevices.contains { $0.deviceType == .builtInUltraWideCamera }
            if hasUltraWide, let firstSwitch = device.virtualDeviceSwitchOverVideoZoomFactors.first {
                factorFor1x = CGFloat(truncating: firstSwitch)
            }
        }
        baseOneXFactor = factorFor1x
        DispatchQueue.main.async {
            self.availableZoomPresets = isFront ? [1.0, 2.0] : [0.5, 1.0, 2.0, 3.0]
            self.selectedZoomLabel = 1.0
        }
    }

    func flipCamera() {
        isFrontCamera.toggle()
        isTorchActive = false
        setupSession(includeAudio: audioDeviceInput != nil)
    }

    func setZoomPreset(_ userMultiplier: Double) {
        selectedZoomLabel = userMultiplier
        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard let currentDevice = self.videoDeviceInput?.device else { return }

            if !self.isFrontCamera && userMultiplier == 0.5 && self.baseOneXFactor == 1.0 && currentDevice.deviceType != .builtInUltraWideCamera {
                if let discreteUW = self.bestCameraDevice(position: .back, preferUltraWideDiscrete: true) {
                    self.swapBackDevice(to: discreteUW, targetZoomFactor: 1.0)
                    return
                }
            } else if !self.isFrontCamera && userMultiplier >= 1.0 && currentDevice.deviceType == .builtInUltraWideCamera {
                if let mainBack = self.bestCameraDevice(position: .back, preferUltraWideDiscrete: false) {
                    self.computeZoomCalibration(for: mainBack, isFront: false)
                    let hw = CGFloat(userMultiplier) * self.baseOneXFactor
                    self.swapBackDevice(to: mainBack, targetZoomFactor: hw)
                    return
                }
            }

            self.applyUserZoom(userMultiplier, animated: true)
        }
    }

    private func swapBackDevice(to newDevice: AVCaptureDevice, targetZoomFactor: CGFloat) {
        guard let newInput = try? AVCaptureDeviceInput(device: newDevice) else { return }
        session.beginConfiguration()
        if let old = videoDeviceInput {
            session.removeInput(old)
        }
        if session.canAddInput(newInput) {
            session.addInput(newInput)
            videoDeviceInput = newInput
        }
        session.commitConfiguration()
        do {
            try newDevice.lockForConfiguration()
            let clamped = max(newDevice.minAvailableVideoZoomFactor, min(targetZoomFactor, min(newDevice.maxAvailableVideoZoomFactor, 12.0)))
            newDevice.videoZoomFactor = clamped
            newDevice.unlockForConfiguration()
        } catch {}
    }

    private func applyUserZoom(_ userMultiplier: Double, animated: Bool) {
        guard let device = videoDeviceInput?.device else { return }
        let rawFactor = CGFloat(userMultiplier) * baseOneXFactor
        let clamped = max(device.minAvailableVideoZoomFactor, min(rawFactor, min(device.maxAvailableVideoZoomFactor, 12.0)))
        do {
            try device.lockForConfiguration()
            if animated {
                device.ramp(toVideoZoomFactor: clamped, withRate: 8.0)
            } else {
                device.videoZoomFactor = clamped
            }
            device.unlockForConfiguration()
        } catch {}
    }

    func toggleLight() {
        if isFrontCamera {
            isRingLightEnabled.toggle()
            return
        }
        sessionQueue.async { [weak self] in
            guard let self, let device = self.videoDeviceInput?.device else { return }
            if device.hasTorch {
                do {
                    try device.lockForConfiguration()
                    let next = (device.torchMode == .off)
                    device.torchMode = next ? .on : .off
                    device.unlockForConfiguration()
                    DispatchQueue.main.async {
                        self.isTorchActive = next
                    }
                } catch {}
            } else {
                DispatchQueue.main.async {
                    self.isRingLightEnabled.toggle()
                }
            }
        }
    }

    func capturePhoto(completion: @escaping (Data?) -> Void) {
        onPhotoCompletion = completion
        let settings = AVCapturePhotoSettings()
        if let device = videoDeviceInput?.device, device.hasFlash && !isFrontCamera && isTorchActive {
            settings.flashMode = .on
        }
        photoOutput.capturePhoto(with: settings, delegate: self)
    }

    /// Records QuickTime `.mov` via `AVCaptureMovieFileOutput` (never raw `.mp4` path!) so `AVAssetExportSession` can transcode to 720p `.mp4`.
    func toggleVideoRecording(completion: @escaping (URL?) -> Void) {
        if movieOutput.isRecording {
            recordingTimer?.invalidate()
            recordingTimer = nil
            movieOutput.stopRecording()
            DispatchQueue.main.async {
                self.isRecordingVideo = false
            }
        } else {
            onVideoCompletion = completion
            let rawMovURL = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("lipslay_studio_raw_\(Int(Date().timeIntervalSince1970)).mov")
            try? FileManager.default.removeItem(at: rawMovURL)
            movieOutput.startRecording(to: rawMovURL, recordingDelegate: self)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.errorBanner = nil
                self.recordingSeconds = 0
                self.isRecordingVideo = true
                self.recordingTimer?.invalidate()
                self.recordingTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                    guard let self else { return }
                    self.recordingSeconds += 1
                    if self.recordingSeconds >= 60 {
                        self.toggleVideoRecording(completion: completion)
                    }
                }
            }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = photo.fileDataRepresentation()
        DispatchQueue.main.async { [weak self] in
            self?.onPhotoCompletion?(data)
            self?.onPhotoCompletion = nil
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        DispatchQueue.main.async { [weak self] in
            self?.isRecordingVideo = false
            if error == nil {
                self?.onVideoCompletion?(outputFileURL)
            } else {
                self?.errorBanner = error?.localizedDescription ?? "Video capture failed."
                self?.onVideoCompletion?(nil)
            }
            self?.onVideoCompletion = nil
        }
    }
}

struct StaffCameraPreviewRepresentable: UIViewRepresentable {
    let session: AVCaptureSession

    final class VideoPreviewUIView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var videoPreviewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> VideoPreviewUIView {
        let view = VideoPreviewUIView()
        view.backgroundColor = .black
        view.videoPreviewLayer.session = session
        view.videoPreviewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: VideoPreviewUIView, context: Context) {
        if uiView.videoPreviewLayer.session !== session {
            uiView.videoPreviewLayer.session = session
        }
    }
}

struct StaffCameraStudioSheet: View {
    @Environment(\.dismiss) private var dismiss
    var title: String = "Pro Camera Studio"
    var mode: StaffCameraStudioMode = .photoAndVideo
    var allowViewOnceToggle: Bool = false
    let onCaptured: (StaffCapturedMedia) -> Void

    @StateObject private var controller = StaffCameraSessionController()
    @State private var captureType: String = "Photo"
    @State private var isViewOnceSelected: Bool = false
    @State private var libraryItem: PhotosPickerItem?
    @State private var pinchBaseZoom: Double = 1.0
    @State private var isTranscodingVideo: Bool = false

    private func formatZoom(_ z: Double) -> String {
        z == floor(z) ? "\(Int(z))x" : String(format: "%.1fx", z)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if !controller.cameraUnavailable {
                StaffCameraPreviewRepresentable(session: controller.session)
                    .ignoresSafeArea()
                    .gesture(
                        MagnificationGesture()
                            .onChanged { scale in
                                let raw = max(0.5, min(3.0, pinchBaseZoom * scale))
                                let snapped: Double = raw < 0.75 ? 0.5 : (raw < 1.5 ? 1.0 : (raw < 2.5 ? 2.0 : 3.0))
                                if snapped != controller.selectedZoomLabel {
                                    controller.setZoomPreset(snapped)
                                }
                            }
                            .onEnded { _ in
                                pinchBaseZoom = controller.selectedZoomLabel
                            }
                    )
            } else {
                VStack(spacing: 16) {
                    Image(systemName: "camera.aperture")
                        .font(.system(size: 54))
                        .foregroundStyle(StaffTheme.gold)
                    Text("Camera Hardware Unavailable")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                    Text("Select a photo or video from your library below, or grant camera access in Settings.")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 36)

                    PhotosPicker(
                        selection: $libraryItem,
                        matching: mode == .photoOnly ? .images : (mode == .videoOnly ? .videos : .any(of: [.images, .videos]))
                    ) {
                        Label("Choose from Photo Library", systemImage: "photo.on.rectangle.angled")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                            .background(StaffTheme.gold)
                            .clipShape(Capsule())
                    }
                }
            }

            if controller.isRingLightEnabled {
                RoundedRectangle(cornerRadius: 36, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white, Color(hex: 0xFFFBEB), Color.white],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 22
                    )
                    .shadow(color: .white.opacity(0.95), radius: 24)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }

            if isTranscodingVideo {
                ZStack {
                    Color.black.opacity(0.72).ignoresSafeArea()
                    VStack(spacing: 12) {
                        ProgressView().tint(StaffTheme.gold).scaleEffect(1.3)
                        Text("Optimizing 720p HD Video (.mp4)...")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                    }
                    .padding(24)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                }
            }

            VStack {
                HStack(spacing: 12) {
                    Button {
                        controller.stop()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Circle())
                    }

                    Spacer()

                    if controller.isRecordingVideo {
                        HStack(spacing: 6) {
                            Circle().fill(Color.red).frame(width: 8, height: 8)
                            Text(String(format: "%02d:%02d", controller.recordingSeconds / 60, controller.recordingSeconds % 60))
                                .font(.caption.monospacedDigit().weight(.heavy))
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.68))
                        .clipShape(Capsule())
                    } else {
                        Text(title)
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Color.black.opacity(0.52))
                            .clipShape(Capsule())
                    }

                    Spacer()

                    Button {
                        controller.toggleLight()
                    } label: {
                        Image(systemName: (controller.isTorchActive || controller.isRingLightEnabled) ? "bolt.circle.fill" : "sun.max.circle")
                            .font(.title3.weight(.bold))
                            .foregroundStyle((controller.isTorchActive || controller.isRingLightEnabled) ? StaffTheme.gold : .white)
                            .frame(width: 40, height: 40)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Circle())
                    }

                    Button {
                        controller.flipCamera()
                    } label: {
                        Image(systemName: "camera.rotate.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Circle())
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)

                if let err = controller.errorBanner {
                    Text(err)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.red.opacity(0.9))
                        .clipShape(Capsule())
                        .padding(.horizontal, 20)
                        .padding(.top, 8)
                }

                Spacer()

                HStack(spacing: 10) {
                    ForEach(controller.availableZoomPresets, id: \.self) { zoom in
                        let selected = abs(controller.selectedZoomLabel - zoom) < 0.05
                        Button {
                            controller.setZoomPreset(zoom)
                            pinchBaseZoom = zoom
                        } label: {
                            Text(formatZoom(zoom))
                                .font(.system(size: 12, weight: .heavy, design: .rounded))
                                .foregroundStyle(selected ? .black : .white)
                                .frame(width: 42, height: 32)
                                .background(selected ? StaffTheme.gold : Color.black.opacity(0.58))
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule().stroke(selected ? StaffTheme.gold : Color.white.opacity(0.25), lineWidth: 1)
                                )
                        }
                    }

                    if allowViewOnceToggle {
                        Button {
                            isViewOnceSelected.toggle()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: isViewOnceSelected ? "1.circle.fill" : "1.circle")
                                Text("Once")
                            }
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(isViewOnceSelected ? .white : StaffTheme.gold)
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(isViewOnceSelected ? StaffTheme.rose : Color.black.opacity(0.58))
                            .clipShape(Capsule())
                        }
                    }
                }
                .padding(.bottom, 10)

                if mode == .photoAndVideo {
                    HStack(spacing: 18) {
                        ForEach(["Photo", "Video"], id: \.self) { tab in
                            let active = captureType == tab
                            Button {
                                captureType = tab
                            } label: {
                                Text(tab.uppercased())
                                    .font(.caption.weight(.heavy))
                                    .tracking(1)
                                    .foregroundStyle(active ? StaffTheme.gold : .white.opacity(0.7))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 5)
                                    .background(active ? Color.white.opacity(0.14) : Color.clear)
                                    .clipShape(Capsule())
                            }
                        }
                    }
                    .padding(.bottom, 8)
                }

                HStack(spacing: 38) {
                    PhotosPicker(
                        selection: $libraryItem,
                        matching: mode == .photoOnly ? .images : (mode == .videoOnly ? .videos : .any(of: [.images, .videos]))
                    ) {
                        Image(systemName: "photo.stack.fill")
                            .font(.title3)
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Circle())
                    }

                    Button {
                        triggerShutter()
                    } label: {
                        ZStack {
                            Circle()
                                .strokeBorder(Color.white, lineWidth: 4)
                                .frame(width: 76, height: 76)
                            if captureType == "Video" {
                                RoundedRectangle(cornerRadius: controller.isRecordingVideo ? 8 : 32)
                                    .fill(StaffTheme.rose)
                                    .frame(
                                        width: controller.isRecordingVideo ? 32 : 60,
                                        height: controller.isRecordingVideo ? 32 : 60
                                    )
                            } else {
                                Circle()
                                    .fill(Color.white)
                                    .frame(width: 62, height: 62)
                            }
                        }
                    }
                    .disabled(controller.cameraUnavailable || isTranscodingVideo)

                    Button {
                        controller.flipCamera()
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
                            .font(.title3)
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Circle())
                    }
                }
                .padding(.bottom, 26)
            }
        }
        .onChange(of: libraryItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), !data.isEmpty {
                    let isVid = item.supportedContentTypes.contains { $0.conforms(to: .movie) || $0.conforms(to: .video) }
                    let ts = Int(Date().timeIntervalSince1970)
                    if isVid {
                        await MainActor.run {
                            controller.errorBanner = nil
                            isTranscodingVideo = true
                        }
                        do {
                            let transcoded = try await StaffVideoTranscoder.transcodeDataTo720pMP4(rawData: data)
                            let captured = StaffCapturedMedia(
                                data: transcoded.data,
                                mimeType: "video/mp4",
                                fileName: "studio_\(ts).mp4",
                                isVideo: true,
                                thumbnailData: transcoded.thumbnailData,
                                isViewOnce: isViewOnceSelected
                            )
                            await MainActor.run {
                                isTranscodingVideo = false
                                controller.stop()
                                onCaptured(captured)
                                dismiss()
                            }
                        } catch {
                            await MainActor.run {
                                isTranscodingVideo = false
                                controller.errorBanner = (error as? StaffApiError)?.message ?? error.localizedDescription
                            }
                        }
                    } else {
                        let captured = StaffCapturedMedia(
                            data: data,
                            mimeType: "image/jpeg",
                            fileName: "studio_\(ts).jpg",
                            isVideo: false,
                            thumbnailData: data,
                            isViewOnce: isViewOnceSelected
                        )
                        await MainActor.run {
                            controller.stop()
                            onCaptured(captured)
                            dismiss()
                        }
                    }
                }
                libraryItem = nil
            }
        }
        .onAppear {
            if mode == .videoOnly { captureType = "Video" }
            if mode == .photoOnly { captureType = "Photo" }
            controller.configureAndStart(includeAudio: mode != .photoOnly)
        }
        .onDisappear {
            controller.stop()
        }
    }

    private func triggerShutter() {
        let ts = Int(Date().timeIntervalSince1970)
        if captureType == "Video" {
            controller.toggleVideoRecording { rawMovURL in
                guard let movURL = rawMovURL else { return }
                isTranscodingVideo = true
                Task {
                    defer { try? FileManager.default.removeItem(at: movURL) }
                    do {
                        let result = try await StaffVideoTranscoder.transcodeTo720pMP4(sourceURL: movURL)
                        try? FileManager.default.removeItem(at: result.mp4URL)
                        let media = StaffCapturedMedia(
                            data: result.data,
                            mimeType: "video/mp4",
                            fileName: "reel_\(ts).mp4",
                            isVideo: true,
                            thumbnailData: result.thumbnailData,
                            isViewOnce: isViewOnceSelected
                        )
                        await MainActor.run {
                            isTranscodingVideo = false
                            controller.stop()
                            onCaptured(media)
                            dismiss()
                        }
                    } catch {
                        await MainActor.run {
                            isTranscodingVideo = false
                            controller.errorBanner = (error as? StaffApiError)?.message ?? error.localizedDescription
                        }
                    }
                }
            }
        } else {
            controller.capturePhoto { photoData in
                guard let data = photoData, !data.isEmpty else { return }
                let media = StaffCapturedMedia(
                    data: data,
                    mimeType: "image/jpeg",
                    fileName: "photo_\(ts).jpg",
                    isVideo: false,
                    thumbnailData: data,
                    isViewOnce: isViewOnceSelected
                )
                controller.stop()
                onCaptured(media)
                dismiss()
            }
        }
    }
}
