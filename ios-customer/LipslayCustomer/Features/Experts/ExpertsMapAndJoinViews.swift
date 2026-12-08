import SwiftUI
import Foundation
import MapKit
import PhotosUI
import UniformTypeIdentifiers

// MARK: - 1. Interactive Native MapKit Panel for Verified Experts (`ExpertsMapPanel.kt` Parity)

struct ExpertPinItem: Identifiable {
    let id: Int
    let name: String
    let shortName: String
    let rating: String
    let avatar: String
    let coordinate: CLLocationCoordinate2D
    let raw: LipslayJSON
}

struct ExpertsMapPanelView: View {
    let experts: [LipslayJSON]
    let citySlug: String

    @State private var isExpanded = false
    @State private var selectedPin: ExpertPinItem?
    @State private var cameraPosition: MapCameraPosition = .region(
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 25.2048, longitude: 55.2708),
            span: MKCoordinateSpan(latitudeDelta: 0.16, longitudeDelta: 0.16)
        )
    )

    private var pinItems: [ExpertPinItem] {
        let baseCenter = Self.cityCenter(for: citySlug)
        return experts.enumerated().map { idx, exp in
            let id = exp.int("id", default: exp.int("user_id", default: 1000 + idx))
            let name = exp.string("name").isEmpty ? exp.string("title", default: "Specialist") : exp.string("name")
            let short = String(name.split(separator: " ").first ?? Substring(name.prefix(10)))
            let rating = exp.string("rating", default: exp.string("average_rating", default: "4.9"))
            let avatar = !exp.string("image").isEmpty ? exp.string("image") : (!exp.string("photo").isEmpty ? exp.string("photo") : exp.string("avatar"))
            var lat = exp.double("latitude", default: exp.double("lat", default: 0))
            var lng = exp.double("longitude", default: exp.double("lng", default: 0))
            if abs(lat) < 1 || abs(lng) < 1 {
                let angle = Double(idx) * 0.85
                let radius = 0.012 + Double(idx % 6) * 0.009
                lat = baseCenter.latitude + sin(angle) * radius
                lng = baseCenter.longitude + cos(angle) * radius
            }
            return ExpertPinItem(
                id: id,
                name: name,
                shortName: short,
                rating: rating,
                avatar: avatar,
                coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lng),
                raw: exp
            )
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topTrailing) {
                Map(position: $cameraPosition) {
                    ForEach(pinItems) { pin in
                        Annotation(pin.shortName, coordinate: pin.coordinate) {
                            Button {
                                selectedPin = pin
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 10, weight: .bold))
                                    Text(pin.shortName)
                                        .font(.system(size: 11, weight: .bold))
                                        .lineLimit(1)
                                    Text("★\(pin.rating)")
                                        .font(.system(size: 10, weight: .heavy))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(selectedPin?.id == pin.id ? LipslayPalette.coral : LipslayPalette.navBlue)
                                .clipShape(Capsule())
                                .shadow(radius: 4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: isExpanded ? 390 : 235)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

                Button {
                    withAnimation(.spring(response: 0.3)) {
                        isExpanded.toggle()
                    }
                } label: {
                    Label(isExpanded ? "Compact" : "Expand Map", systemImage: isExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(LipslayPalette.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial)
                        .clipShape(Capsule())
                        .padding(10)
                }
                .buttonStyle(.plain)
            }

            if let sel = selectedPin {
                HStack(spacing: 12) {
                    LipslayAsyncImage(path: sel.avatar)
                        .frame(width: 50, height: 50)
                        .clipShape(Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sel.name)
                            .font(.titleSmall)
                            .foregroundStyle(LipslayPalette.ink)
                        Text("★ \(sel.rating) • Doorstep & Studio Available")
                            .font(.caption)
                            .foregroundStyle(LipslayPalette.mute)
                    }
                    Spacer()
                    NavigationLink {
                        ExpertProfileView(expertSummary: sel.raw)
                    } label: {
                        Text("View Profile")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(LipslayPalette.coral)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        let urlStr = "https://maps.apple.com/?daddr=\(sel.coordinate.latitude),\(sel.coordinate.longitude)&dirflg=d"
                        if let u = URL(string: urlStr) {
                            UIApplication.shared.open(u)
                        }
                    } label: {
                        Image(systemName: "location.north.line.fill")
                            .foregroundStyle(LipslayPalette.navBlue)
                            .frame(width: 34, height: 34)
                            .background(LipslayPalette.pageBg)
                            .clipShape(Circle())
                    }
                }
                .padding(12)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            }
        }
        .onChange(of: citySlug) { _, slug in
            let center = Self.cityCenter(for: slug)
            cameraPosition = .region(
                MKCoordinateRegion(
                    center: center,
                    span: MKCoordinateSpan(latitudeDelta: 0.16, longitudeDelta: 0.16)
                )
            )
            selectedPin = nil
        }
    }

    static func cityCenter(for slug: String) -> CLLocationCoordinate2D {
        switch slug.lowercased() {
        case "abu-dhabi": return CLLocationCoordinate2D(latitude: 24.4539, longitude: 54.3773)
        case "sharjah": return CLLocationCoordinate2D(latitude: 25.3463, longitude: 55.4209)
        case "ajman": return CLLocationCoordinate2D(latitude: 25.4052, longitude: 55.5136)
        case "ras-al-khaimah": return CLLocationCoordinate2D(latitude: 25.7895, longitude: 55.9432)
        case "fujairah": return CLLocationCoordinate2D(latitude: 25.1288, longitude: 56.3265)
        case "umm-al-quwain": return CLLocationCoordinate2D(latitude: 25.5647, longitude: 55.5552)
        default: return CLLocationCoordinate2D(latitude: 25.2048, longitude: 55.2708)
        }
    }
}

// MARK: - 2. Become an Expert / Salon Partner Application Flow (`ExpertJoinScreens.kt` Parity)
// Supports multi-select designations, multi-select UAE zones, PhotosPicker AND PDF/Image `fileImporter`!

struct ExpertJoinView: View {
    @ObservedObject private var session = SessionStore.shared
    @State private var hubStatus: String = ""
    @State private var joined: Bool = false
    @State private var rejectReason: String = ""
    @State private var fullName: String = SessionStore.shared.name
    @State private var phone: String = SessionStore.shared.phone
    @State private var whatsapp: String = SessionStore.shared.phone

    @State private var selectedDesignationIds: Set<Int> = [1]
    @State private var selectedZoneIds: Set<Int> = [1]
    @State private var zoneFilterSearch: String = ""

    @State private var designations: [(id: Int, name: String)] = [
        (1, "Bridal & Glam Makeup Artist"),
        (2, "Hair Stylist & Keratin Specialist"),
        (3, "Nail Art, Gel & Lash Technician"),
        (4, "Certified Spa & Massage Therapist"),
        (5, "HydraFacial & Skin Aesthetics Specialist"),
        (6, "Men's Grooming & Master Barber")
    ]
    @State private var zones: [(id: Int, name: String)] = [
        (1, "Dubai — Marina, Downtown & JVC"),
        (2, "Abu Dhabi — Corniche, Reem & Khalifa City"),
        (3, "Sharjah — Al Majaz, Al Nahda & Muwaileh"),
        (4, "Ajman — Corniche & Al Nuaimiya"),
        (5, "Ras Al Khaimah — Al Hamra & Mina Al Arab"),
        (6, "Fujairah & Umm Al Quwain")
    ]

    @State private var kycPickerItem: PhotosPickerItem?
    @State private var showPdfFileImporter = false
    @State private var kycDocumentData: Data?
    @State private var kycDocumentFilename: String = ""
    @State private var kycDocumentMimeType: String = "image/jpeg"

    @State private var agreedTerms = true
    @State private var isSubmitting = false
    @State private var submittedOk = false
    @State private var errorText: String?

    private let api = AppEnvironment.shared.api

    private var filteredZones: [(id: Int, name: String)] {
        let q = zoneFilterSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return zones }
        return zones.filter { $0.name.lowercased().contains(q) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                LipslayBackBar(title: "Become a Partner")

                // Hero Banner
                VStack(alignment: .leading, spacing: 8) {
                    Text("JOIN LIPSLAY PARTNER NETWORK • ALL 7 UAE EMIRATES")
                        .font(.labelSmall.weight(.heavy))
                        .foregroundStyle(LipslayPalette.luxeGoldChampagne)
                    Text("Earn AED 8,000–25,000/mo as a Verified Specialist or Agency")
                        .font(.headlineSmall)
                        .foregroundStyle(.white)
                    Text("Keep up to 85% payout, instant Stripe & Wallet settlements, plus dedicated UAE driver support.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.88))
                }
                .padding(20)
                .background(LipslayGradients.heroNavy)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .padding(.horizontal, 16)

                if submittedOk || joined || !hubStatus.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: hubStatus == "approved" ? "checkmark.seal.fill" : "clock.badge.checkmark.fill")
                                .font(.title2)
                                .foregroundStyle(hubStatus == "approved" ? LipslayPalette.emerald : LipslayPalette.luxeGold)
                            Text("Application Status: \((hubStatus.isEmpty ? "Pending Review" : hubStatus).capitalized)")
                                .font(.titleMedium)
                                .foregroundStyle(LipslayPalette.ink)
                        }
                        if !rejectReason.isEmpty {
                            Text("Note: \(rejectReason)")
                                .font(.bodySmall)
                                .foregroundStyle(LipslayPalette.danger)
                        } else {
                            Text("Our UAE Onboarding Desk is verifying your profile. Once approved, sign in to the Lipslay Staff Pro app to accept live bookings.")
                                .font(.bodySmall)
                                .foregroundStyle(LipslayPalette.mute)
                        }
                    }
                    .padding(16)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md))
                    .padding(.horizontal, 16)
                }

                // Application Form
                VStack(alignment: .leading, spacing: 14) {
                    Text("Specialist / Salon Partner Application")
                        .font(.titleMedium)
                        .foregroundStyle(LipslayPalette.ink)

                    TextField("Full Legal / Brand Name", text: $fullName)
                        .padding(12)
                        .background(LipslayPalette.pageBg)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.xs))

                    TextField("UAE Mobile (+971...)", text: $phone)
                        .keyboardType(.phonePad)
                        .padding(12)
                        .background(LipslayPalette.pageBg)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.xs))

                    TextField("WhatsApp Number (+971...)", text: $whatsapp)
                        .keyboardType(.phonePad)
                        .padding(12)
                        .background(LipslayPalette.pageBg)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.xs))

                    // Multi-Select Specialties / Designations
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Specialties & Designations (\(selectedDesignationIds.count) selected)")
                            .font(.labelLarge)
                            .foregroundStyle(LipslayPalette.ink)

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(designations, id: \.id) { item in
                                let selected = selectedDesignationIds.contains(item.id)
                                Button {
                                    if selected && selectedDesignationIds.count > 1 {
                                        selectedDesignationIds.remove(item.id)
                                    } else {
                                        selectedDesignationIds.insert(item.id)
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                            .font(.caption)
                                        Text(item.name)
                                            .font(.caption.weight(.semibold))
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        Spacer(minLength: 0)
                                    }
                                    .foregroundStyle(selected ? .white : LipslayPalette.ink)
                                    .padding(10)
                                    .background(selected ? LipslayPalette.coral : LipslayPalette.pageBg)
                                    .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Multi-Select Coverage Zones
                    VStack(alignment: .leading, spacing: 8) {
                        Text("UAE Coverage Zones (\(selectedZoneIds.count) selected)")
                            .font(.labelLarge)
                            .foregroundStyle(LipslayPalette.ink)

                        if zones.count > 6 {
                            TextField("Filter UAE zones…", text: $zoneFilterSearch)
                                .padding(10)
                                .background(LipslayPalette.pageBg)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                        }

                        VStack(spacing: 6) {
                            ForEach(filteredZones.prefix(24), id: \.id) { z in
                                let selected = selectedZoneIds.contains(z.id)
                                Button {
                                    if selected && selectedZoneIds.count > 1 {
                                        selectedZoneIds.remove(z.id)
                                    } else {
                                        selectedZoneIds.insert(z.id)
                                    }
                                } label: {
                                    HStack {
                                        Image(systemName: selected ? "checkmark.square.fill" : "square")
                                            .foregroundStyle(selected ? LipslayPalette.navBlue : LipslayPalette.mute)
                                        Text(z.name)
                                            .font(.bodySmall)
                                            .foregroundStyle(LipslayPalette.ink)
                                        Spacer()
                                    }
                                    .padding(10)
                                    .background(LipslayPalette.pageBg)
                                    .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // KYC Upload: Supports BOTH Photo Library AND PDF/Document File Importer!
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Emirates ID / Trade License (PDF or Photo)")
                            .font(.labelLarge)
                            .foregroundStyle(LipslayPalette.ink)

                        HStack(spacing: 10) {
                            PhotosPicker(selection: $kycPickerItem, matching: .images) {
                                HStack(spacing: 6) {
                                    Image(systemName: "photo.fill")
                                    Text("Choose Photo")
                                }
                                .font(.caption.weight(.bold))
                                .foregroundStyle(LipslayPalette.navBlue)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(LipslayPalette.pageBg)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                            }

                            Button {
                                showPdfFileImporter = true
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "doc.badge.plus")
                                    Text("Upload PDF / File")
                                }
                                .font(.caption.weight(.bold))
                                .foregroundStyle(LipslayPalette.coral)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(LipslayPalette.pageBg)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                            }
                            .buttonStyle(.plain)
                        }

                        if !kycDocumentFilename.isEmpty {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(LipslayPalette.emerald)
                                Text("Attached: \(kycDocumentFilename)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(LipslayPalette.ink)
                                    .lineLimit(1)
                                Spacer()
                                Button {
                                    kycDocumentData = nil
                                    kycDocumentFilename = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(LipslayPalette.mute)
                                }
                            }
                            .padding(.horizontal, 8)
                        }
                    }
                    .onChange(of: kycPickerItem) { _, item in
                        guard let item else { return }
                        Task {
                            if let data = try? await item.loadTransferable(type: Data.self) {
                                kycDocumentData = data
                                kycDocumentFilename = "kyc_photo.jpg"
                                kycDocumentMimeType = "image/jpeg"
                            }
                        }
                    }
                    .fileImporter(
                        isPresented: $showPdfFileImporter,
                        allowedContentTypes: [.pdf, .jpeg, .png],
                        allowsMultipleSelection: false
                    ) { result in
                        if case .success(let urls) = result, let url = urls.first {
                            let accessed = url.startAccessingSecurityScopedResource()
                            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                            if let data = try? Data(contentsOf: url) {
                                kycDocumentData = data
                                kycDocumentFilename = url.lastPathComponent
                                let ext = url.pathExtension.lowercased()
                                kycDocumentMimeType = ext == "pdf" ? "application/pdf" : (ext == "png" ? "image/png" : "image/jpeg")
                            }
                        }
                    }

                    Toggle("I agree to Lipslay UAE Partner Hygiene & Zero-Tolerance Standards", isOn: $agreedTerms)
                        .font(.caption)
                        .tint(LipslayPalette.coral)

                    if let err = errorText {
                        Text(err).font(.caption).foregroundStyle(LipslayPalette.danger)
                    }

                    LipslayPrimaryButton(
                        title: "Submit Partner Application",
                        icon: "paperplane.fill",
                        enabled: agreedTerms && !fullName.trimmingCharacters(in: .whitespaces).isEmpty && !selectedDesignationIds.isEmpty && !selectedZoneIds.isEmpty,
                        busy: isSubmitting
                    ) {
                        Task { await submitApplication() }
                    }
                }
                .padding(16)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .navigationBarHidden(true)
        .task {
            await loadMetaAndHub()
        }
    }

    private func loadMetaAndHub() async {
        if let hub = try? await api.get("/expert/hub") {
            joined = hub.bool("joined")
            hubStatus = hub.string("status")
            rejectReason = hub.string("reject_reason")
        }
        if let meta = try? await api.get("/expert/meta") {
            let subs = meta.jsonArray("subtitles")
            if !subs.isEmpty {
                let parsed = subs.compactMap { s -> (id: Int, name: String)? in
                    let id = s.int("id")
                    let n = s.string("name")
                    return (id > 0 && !n.isEmpty) ? (id, n) : nil
                }
                if !parsed.isEmpty {
                    designations = parsed
                    if let first = parsed.first { selectedDesignationIds = [first.id] }
                }
            }
            let zArr = meta.jsonArray("zones")
            if !zArr.isEmpty {
                let parsedZones = zArr.compactMap { z -> (id: Int, name: String)? in
                    let id = z.int("id")
                    let n = z.string("name")
                    return (id > 0 && !n.isEmpty) ? (id, n) : nil
                }
                if !parsedZones.isEmpty {
                    zones = parsedZones
                    if let first = parsedZones.first { selectedZoneIds = [first.id] }
                }
            }
        }
    }

    private func submitApplication() async {
        isSubmitting = true
        errorText = nil
        defer { isSubmitting = false }
        let sortedDesigs = Array(selectedDesignationIds).sorted()
        let sortedZones = Array(selectedZoneIds).sorted()
        do {
            if let kycData = kycDocumentData {
                var extras: [String: String] = [
                    "name": fullName,
                    "phone": phone,
                    "whatsapp": whatsapp.isEmpty ? phone : whatsapp,
                    "country_id": "1",
                    "agreement": "1"
                ]
                for (i, dId) in sortedDesigs.enumerated() {
                    extras["designation_ids[\(i)]"] = "\(dId)"
                }
                for (i, zId) in sortedZones.enumerated() {
                    extras["zone_ids[\(i)]"] = "\(zId)"
                }
                _ = try await api.postMultipart(
                    "/expert/apply",
                    fileData: kycData,
                    filename: kycDocumentFilename.isEmpty ? "kyc_document.jpg" : kycDocumentFilename,
                    fieldName: "kyc_document",
                    mimeType: kycDocumentMimeType,
                    extras: extras
                )
            } else {
                _ = try await api.post("/expert/apply", [
                    "name": fullName,
                    "phone": phone,
                    "whatsapp": whatsapp.isEmpty ? phone : whatsapp,
                    "country_id": 1,
                    "designation_ids": sortedDesigs,
                    "zone_ids": sortedZones,
                    "service_ids": [],
                    "agreement": "1"
                ])
            }
            submittedOk = true
            hubStatus = "pending"
        } catch {
            errorText = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }
}
