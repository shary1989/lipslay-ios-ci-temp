import SwiftUI

// MARK: - 3-Step Partner Onboarding Wizard (`/partner/onboarding-wizard`)

private struct StaffOnboardingCategoryItem: Identifiable, Hashable {
    let id: Int
    let title: String
}

private struct StaffOnboardingZoneItem: Identifiable, Hashable {
    let id: Int
    let name: String
    let emirate: String
}

struct StaffPartnerOnboardingWizardView: View {
    @Environment(\.dismiss) private var dismiss
    var onCompleted: (() -> Void)? = nil

    init(onCompleted: (() -> Void)? = nil) {
        self.onCompleted = onCompleted
    }

    @State private var isLoading: Bool = true
    @State private var isSubmitting: Bool = false
    @State private var currentStep: Int = 1

    @State private var errorBanner: String?
    @State private var statusBanner: String?

    // Step 1: Account Mode, Categories & Starter Service
    @State private var partyType: String = "freelancer" // "freelancer" | "agency"
    @State private var companyName: String = ""
    @State private var tradeLicenseNo: String = ""
    @State private var designation: String = ""
    @State private var genderServed: String = "female" // "female" | "male" | "both"
    @State private var availableCategories: [StaffOnboardingCategoryItem] = []
    @State private var selectedCategories: Set<String> = []
    @State private var firstServiceName: String = ""
    @State private var firstServicePrice: String = ""
    @State private var firstServiceDuration: Int = 60
    @State private var bio: String = ""
    @State private var experienceYears: String = ""
    @State private var homeServiceEnabled: Bool = true
    @State private var salonVisitEnabled: Bool = false

    // Step 2: UAE Emirate, Coverage Zones, 3-65km Radius & Daily Working Hours (09:00-22:00)
    @State private var selectedEmirate: String = "Dubai"
    @State private var availableZones: [StaffOnboardingZoneItem] = []
    @State private var selectedZoneIds: Set<Int> = []
    @State private var zoneSearch: String = ""
    @State private var radiusKm: Double = 25
    @State private var enableDefaultHours: Bool = true
    @State private var workingStartHour: String = "09:00"
    @State private var workingEndHour: String = "22:00"

    // Step 3: Emirates ID / Trade License Ref, KYC Summary, Team Size & Go Live
    @State private var emiratesIdRef: String = ""
    @State private var hasKycDocs: Bool = false
    @State private var kycStatus: String = "draft"
    @State private var agencyTeamCount: Int = 0
    @State private var teamSize: Int = 1
    @State private var onboardingComplete: Bool = false

    private let quickBeautySpecialties: [String] = [
        "Hair Stylist & Colorist",
        "Certified Massage Therapist",
        "Bridal & Glam Makeup Artist",
        "Nail Art & Russian Manicure",
        "HydraFacial & Skin Specialist",
        "Eyelash & Brow Artist",
        "Moroccan Hammam Specialist",
        "Master Barber & Grooming"
    ]

    private let durationOptions: [Int] = [30, 45, 60, 90, 120, 180]
    private let startHourOptions: [String] = ["07:00", "08:00", "09:00", "10:00", "11:00", "12:00"]
    private let endHourOptions: [String] = ["18:00", "19:00", "20:00", "21:00", "22:00", "23:00"]

    private var filteredZones: [StaffOnboardingZoneItem] {
        let q = zoneSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return availableZones.filter { z in
            let emirateMatch = z.emirate.isEmpty || z.emirate.localizedCaseInsensitiveContains(selectedEmirate)
            if q.isEmpty {
                return emirateMatch
            }
            return z.name.localizedCaseInsensitiveContains(q) || z.emirate.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let status = statusBanner {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(.white)
                    Text(status)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button("Dismiss") { statusBanner = nil }
                        .font(.caption2.weight(.heavy))
                        .foregroundStyle(.white.opacity(0.85))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(StaffTheme.emerald.opacity(0.92))
            }

            if let err = errorBanner {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.white)
                    Text(err)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button("Dismiss") { errorBanner = nil }
                        .font(.caption2.weight(.heavy))
                        .foregroundStyle(.white.opacity(0.85))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(StaffPalette.danger.opacity(0.92))
            }

            if isLoading {
                Spacer()
                VStack(spacing: 12) {
                    ProgressView().tint(StaffTheme.gold)
                    Text("Loading Partner Setup Wizard...")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StaffTheme.textMuted)
                }
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        stepProgressHeader

                        if currentStep == 1 {
                            step1ServicesView
                        } else if currentStep == 2 {
                            step2CoverageView
                        } else {
                            step3GoLiveView
                        }
                    }
                    .padding(16)
                }
            }
        }
        .background(StaffTheme.background.ignoresSafeArea())
        .navigationTitle("Partner Quick Setup")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadWizardState()
        }
    }

    // MARK: - 3-Step Pill Progress Header

    private var stepProgressHeader: some View {
        HStack(spacing: 8) {
            let steps: [(num: Int, title: String)] = [
                (1, partyType == "agency" ? "1. Agency" : "1. Services"),
                (2, "2. Coverage"),
                (3, "3. Go Live")
            ]
            ForEach(steps, id: \.num) { item in
                let isActive = currentStep == item.num
                let isDone = currentStep > item.num
                Button {
                    if !isSubmitting && item.num <= max(currentStep, onboardingComplete ? 3 : currentStep) {
                        currentStep = item.num
                    }
                } label: {
                    HStack(spacing: 5) {
                        if isDone {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption2)
                        }
                        Text(item.title)
                            .font(.caption.weight(.bold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isActive ? .white : (isDone ? StaffTheme.emerald : StaffTheme.textMuted))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(
                        isActive ? StaffPalette.coral :
                            (isDone ? StaffTheme.emerald.opacity(0.16) : StaffTheme.surface)
                    )
                    .clipShape(Capsule())
                    .overlay(
                        Capsule().stroke(
                            isActive ? StaffPalette.coral : (isDone ? StaffTheme.emerald.opacity(0.6) : StaffTheme.border),
                            lineWidth: 1
                        )
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Step 1: Account Mode, Service Categories & Starter Service

    private var step1ServicesView: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Account Mode")
                    .font(.subheadline.weight(.heavy))
                    .foregroundStyle(StaffTheme.ink)

                HStack(spacing: 10) {
                    accountModeChip(
                        mode: "freelancer",
                        title: "Freelancer",
                        subtitle: "Independent Specialist",
                        icon: "person.fill.checkmark"
                    )
                    accountModeChip(
                        mode: "agency",
                        title: "Salon / Spa Agency",
                        subtitle: "Multi-Specialist Team",
                        icon: "building.2.fill"
                    )
                }
            }
            .padding(14)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))

            VStack(alignment: .leading, spacing: 12) {
                if partyType == "agency" {
                    Text("Salon / Agency Details")
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(StaffTheme.ink)

                    TextField("Salon / Agency Legal Name *", text: $companyName)
                        .padding(12)
                        .background(StaffTheme.surfaceElevated)
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    TextField("Trade License No. (Optional)", text: $tradeLicenseNo)
                        .padding(12)
                        .background(StaffTheme.surfaceElevated)
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                } else {
                    Text("Your Main Beauty Specialty")
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(StaffTheme.ink)

                    TextField("Specialty / Title * (e.g. Senior Beautician)", text: $designation)
                        .padding(12)
                        .background(StaffTheme.surfaceElevated)
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(quickBeautySpecialties, id: \.self) { preset in
                                let selected = designation.caseInsensitiveCompare(preset) == .orderedSame
                                Button {
                                    designation = preset
                                } label: {
                                    Text(preset)
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(selected ? .black : StaffTheme.ink)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 7)
                                        .background(selected ? StaffTheme.gold : StaffTheme.surfaceElevated)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                Divider().background(StaffTheme.border)

                Text("Service Categories")
                    .font(.subheadline.weight(.heavy))
                    .foregroundStyle(StaffTheme.ink)

                let categoryNames: [String] = availableCategories.isEmpty
                    ? StaffBeautyCatalog.canonicalCategoryGroups.map { $0.group }
                    : availableCategories.map { $0.title }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                    ForEach(categoryNames, id: \.self) { cat in
                        let isSelected = selectedCategories.contains(cat)
                        Button {
                            if isSelected {
                                selectedCategories.remove(cat)
                            } else {
                                selectedCategories.insert(cat)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .font(.caption2)
                                Text(cat)
                                    .font(.caption2.weight(.bold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(isSelected ? .white : StaffTheme.textMuted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(isSelected ? StaffPalette.coral.opacity(0.22) : StaffTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(isSelected ? StaffPalette.coral : StaffTheme.border, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Text("Clients Served (Gender Routing)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(StaffTheme.textMuted)

                HStack(spacing: 8) {
                    ForEach([("female", "Ladies Only"), ("male", "Men Only"), ("both", "Everyone")], id: \.0) { item in
                        let active = genderServed == item.0
                        Button {
                            genderServed = item.0
                        } label: {
                            Text(item.1)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(active ? .white : StaffTheme.textMuted)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(active ? StaffPalette.coral : StaffTheme.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider().background(StaffTheme.border)

                Text("Experience, Bio & Service Delivery")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(StaffTheme.textMuted)

                TextField("Years of Experience (e.g. 5)", text: $experienceYears)
                    .keyboardType(.numberPad)
                    .padding(12)
                    .background(StaffTheme.surfaceElevated)
                    .foregroundStyle(StaffTheme.ink)
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                TextField("Short Professional Bio (visible on storefront)", text: $bio, axis: .vertical)
                    .lineLimit(2...4)
                    .padding(12)
                    .background(StaffTheme.surfaceElevated)
                    .foregroundStyle(StaffTheme.ink)
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                Toggle("Home-Visit Mobile Service", isOn: $homeServiceEnabled)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(StaffTheme.ink)
                    .tint(StaffPalette.coral)

                Toggle("In-Salon / Studio Visits", isOn: $salonVisitEnabled)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(StaffTheme.ink)
                    .tint(StaffPalette.coral)
            }
            .padding(14)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))

            VStack(alignment: .leading, spacing: 10) {
                Text("Starter Service (Optional — Add More Anytime)")
                    .font(.subheadline.weight(.heavy))
                    .foregroundStyle(StaffTheme.ink)

                TextField("Service Title (e.g. Moroccan Bath & Glow)", text: $firstServiceName)
                    .padding(12)
                    .background(StaffTheme.surfaceElevated)
                    .foregroundStyle(StaffTheme.ink)
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                HStack(spacing: 10) {
                    TextField("AED Price (e.g. 250)", text: $firstServicePrice)
                        .keyboardType(.decimalPad)
                        .padding(12)
                        .background(StaffTheme.surfaceElevated)
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    Menu {
                        ForEach(durationOptions, id: \.self) { mins in
                            Button("\(mins) mins") {
                                firstServiceDuration = mins
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "clock")
                            Text("\(firstServiceDuration) min")
                                .fontWeight(.bold)
                            Image(systemName: "chevron.down")
                                .font(.caption2)
                        }
                        .font(.caption)
                        .foregroundStyle(StaffTheme.gold)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 13)
                        .background(StaffTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(StaffTheme.gold.opacity(0.45), lineWidth: 1))
                    }
                }
            }
            .padding(14)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))

            StaffPrimaryButton(title: "Save & Next: Coverage", icon: "arrow.right", busy: isSubmitting) {
                Task { await saveStep1() }
            }
        }
    }

    private func accountModeChip(mode: String, title: String, subtitle: String, icon: String) -> some View {
        let selected = partyType == mode
        return Button {
            partyType = mode
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .foregroundStyle(selected ? StaffPalette.coral : StaffTheme.textMuted)
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(StaffPalette.coral)
                    }
                }
                Text(title)
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(StaffTheme.ink)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(StaffTheme.textMuted)
                    .lineLimit(1)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? StaffPalette.coral.opacity(0.16) : StaffTheme.surfaceElevated)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(selected ? StaffPalette.coral : StaffTheme.border, lineWidth: 1.2)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Step 2: UAE Emirate, Coverage Zones, 3-65 km Radius & Daily Working Hours

    private var step2CoverageView: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                Label("UAE Emirate & Coverage Zones", systemImage: "mappin.and.ellipse")
                    .font(.subheadline.weight(.heavy))
                    .foregroundStyle(StaffTheme.ink)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(StaffConfig.uaeEmirates, id: \.self) { emirate in
                            let active = selectedEmirate == emirate
                            Button {
                                selectedEmirate = emirate
                            } label: {
                                Text(emirate)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(active ? .black : StaffTheme.ink)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(active ? StaffTheme.gold : StaffTheme.surfaceElevated)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // 3...65 km Radius Slider
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Home-Visit Service Radius")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Spacer()
                        Text("\(Int(radiusKm.rounded())) km")
                            .font(.subheadline.weight(.black))
                            .foregroundStyle(StaffTheme.gold)
                    }
                    Slider(value: $radiusKm, in: 3...65, step: 1)
                        .tint(StaffPalette.coral)
                    HStack {
                        Text("3 km (Local)")
                        Spacer()
                        Text("65 km (Inter-Emirate)")
                    }
                    .font(.caption2)
                    .foregroundStyle(StaffTheme.textMuted)
                }
                .padding(12)
                .background(StaffTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: 12))

                if !availableZones.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(StaffTheme.textMuted)
                        TextField("Search zones in \(selectedEmirate) (\(selectedZoneIds.count) selected)", text: $zoneSearch)
                            .font(.caption)
                            .foregroundStyle(StaffTheme.ink)
                    }
                    .padding(10)
                    .background(StaffTheme.surfaceElevated)
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                    let zonesSlice = Array(filteredZones.prefix(24))
                    if zonesSlice.isEmpty {
                        Text("No specific zones matched in \(selectedEmirate). Your \(Int(radiusKm.rounded())) km service radius will cover nearby areas.")
                            .font(.caption2)
                            .foregroundStyle(StaffTheme.textMuted)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
                            ForEach(zonesSlice) { zone in
                                let isSelected = selectedZoneIds.contains(zone.id)
                                Button {
                                    if isSelected {
                                        selectedZoneIds.remove(zone.id)
                                    } else {
                                        selectedZoneIds.insert(zone.id)
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: isSelected ? "checkmark.circle.fill" : "plus.circle")
                                            .font(.caption2)
                                        Text(zone.name)
                                            .font(.caption2.weight(.semibold))
                                            .lineLimit(1)
                                    }
                                    .foregroundStyle(isSelected ? .white : StaffTheme.textMuted)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(isSelected ? StaffTheme.emerald.opacity(0.22) : StaffTheme.surfaceElevated)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10)
                                            .stroke(isSelected ? StaffTheme.emerald : StaffTheme.border, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(14)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))

            // Daily Working Hours (09:00 - 22:00)
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: $enableDefaultHours) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Daily Working Hours (09:00–22:00)")
                            .font(.subheadline.weight(.heavy))
                            .foregroundStyle(StaffTheme.ink)
                        Text("Enable instant booking slots across your UAE operating window")
                            .font(.caption2)
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                }
                .tint(StaffPalette.coral)

                if enableDefaultHours {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Opens At")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(StaffTheme.textMuted)
                            Menu {
                                ForEach(startHourOptions, id: \.self) { t in
                                    Button(t) { workingStartHour = t }
                                }
                            } label: {
                                HStack {
                                    Text(workingStartHour)
                                        .fontWeight(.bold)
                                    Spacer()
                                    Image(systemName: "chevron.down").font(.caption2)
                                }
                                .font(.caption)
                                .foregroundStyle(StaffTheme.ink)
                                .padding(10)
                                .background(StaffTheme.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Closes At")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(StaffTheme.textMuted)
                            Menu {
                                ForEach(endHourOptions, id: \.self) { t in
                                    Button(t) { workingEndHour = t }
                                }
                            } label: {
                                HStack {
                                    Text(workingEndHour)
                                        .fontWeight(.bold)
                                    Spacer()
                                    Image(systemName: "chevron.down").font(.caption2)
                                }
                                .font(.caption)
                                .foregroundStyle(StaffTheme.ink)
                                .padding(10)
                                .background(StaffTheme.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }
                }
            }
            .padding(14)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))

            HStack(spacing: 10) {
                Button {
                    if !isSubmitting { currentStep = 1 }
                } label: {
                    Text("Back")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)
                        .frame(width: 92, height: 48)
                        .background(StaffTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(StaffTheme.border, lineWidth: 1))
                }
                .disabled(isSubmitting)

                StaffPrimaryButton(title: "Save & Next: Verification", icon: "arrow.right", busy: isSubmitting) {
                    Task { await saveStep2() }
                }
            }
        }
    }

    // MARK: - Step 3: Emirates ID / Trade License Ref, KYC Readiness, Team Size & Save & Go Live

    private var step3GoLiveView: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Starter Plan Badge
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(StaffTheme.emerald.opacity(0.18))
                        .frame(width: 42, height: 42)
                    Image(systemName: "checkmark.seal.fill")
                        .font(.title3)
                        .foregroundStyle(StaffTheme.emerald)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Zero Upfront Starter Plan Active")
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(StaffTheme.ink)
                    Text("AED 0 subscription • Pay platform commission only on completed bookings")
                        .font(.caption2)
                        .foregroundStyle(StaffTheme.textMuted)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.emerald.opacity(0.45), lineWidth: 1))

            // Emirates ID / Trade License Reference & KYC Readiness Summary
            VStack(alignment: .leading, spacing: 12) {
                Text("Verification & KYC Readiness")
                    .font(.subheadline.weight(.heavy))
                    .foregroundStyle(StaffTheme.ink)

                if partyType == "agency" {
                    TextField("DED Trade License Reference (e.g. CN-1234567)", text: $tradeLicenseNo)
                        .padding(12)
                        .background(StaffTheme.surfaceElevated)
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                } else {
                    TextField("Emirates ID Reference (Optional, e.g. 784-XXXX-XXXXXXX-X)", text: $emiratesIdRef)
                        .padding(12)
                        .background(StaffTheme.surfaceElevated)
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                HStack(spacing: 12) {
                    Image(systemName: hasKycDocs ? "doc.badge.checkmark" : "person.text.rectangle")
                        .font(.title3)
                        .foregroundStyle(hasKycDocs ? StaffTheme.emerald : StaffTheme.gold)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(partyType == "agency" ? "Trade License & Owner ID" : "Emirates ID / Passport KYC")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Text(hasKycDocs ? "Documents uploaded (\(kycStatus.capitalized))" : "Status: \(kycStatus.capitalized) • Upload now or anytime in KYC Docs")
                            .font(.caption2)
                            .foregroundStyle(hasKycDocs ? StaffTheme.emerald : StaffTheme.textMuted)
                    }
                    Spacer()
                    NavigationLink(destination: StaffKYCDocsView()) {
                        Text(hasKycDocs ? "View KYC" : "Upload KYC")
                            .font(.caption2.weight(.heavy))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(StaffTheme.gold)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(12)
                .background(StaffTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .padding(14)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))

            // Optional Team Size & Agency Roster Shortcut
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Team Size (Optional)")
                            .font(.subheadline.weight(.heavy))
                            .foregroundStyle(StaffTheme.ink)
                        Text(partyType == "agency" ? "\(agencyTeamCount) specialists currently linked" : "Solo specialist or multi-stylist setup")
                            .font(.caption2)
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                    Spacer()
                    Stepper("\(teamSize) \(teamSize == 1 ? "Member" : "Members")", value: $teamSize, in: 1...50)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(StaffTheme.gold)
                        .fixedSize()
                }

                if partyType == "agency" {
                    NavigationLink(destination: StaffAgencyTeamView()) {
                        HStack {
                            Image(systemName: "person.3.fill")
                            Text("Manage Salon / Agency Specialists")
                                .font(.caption.weight(.bold))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                        }
                        .foregroundStyle(StaffPalette.navBlue)
                        .padding(11)
                        .background(StaffPalette.navBlue.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))

            // Setup Summary
            VStack(alignment: .leading, spacing: 6) {
                Text("STOREFRONT LAUNCH SUMMARY")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(StaffTheme.gold)
                summaryLine("Mode", value: partyType == "agency" ? "Salon / Spa Agency (\(companyName.isEmpty ? "Salon" : companyName))" : "Freelancer (\(designation.isEmpty ? "Beauty Specialist" : designation))")
                summaryLine("Coverage", value: "\(selectedEmirate) • \(Int(radiusKm.rounded())) km radius (\(selectedZoneIds.count) zones)")
                summaryLine("Hours", value: enableDefaultHours ? "\(workingStartHour) – \(workingEndHour) Daily" : "Custom Schedule")
                if !firstServiceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    summaryLine("Starter Service", value: "\(firstServiceName) (\(firstServiceDuration)m)")
                }
            }
            .padding(14)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))

            StaffPrimaryButton(title: "Save & Go Live", icon: "bolt.horizontal.circle.fill", busy: isSubmitting) {
                Task { await saveAndGoLive() }
            }

            Button {
                if !isSubmitting { currentStep = 2 }
            } label: {
                Text("Back to Coverage")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(StaffTheme.textMuted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .disabled(isSubmitting)
        }
    }

    private func summaryLine(_ title: String, value: String) -> some View {
        HStack(alignment: .top) {
            Text(title)
                .font(.caption2.weight(.bold))
                .foregroundStyle(StaffTheme.textMuted)
                .frame(width: 96, alignment: .leading)
            Text(value)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(StaffTheme.ink)
            Spacer()
        }
    }

    // MARK: - Local Draft & Live Networking (`staff/profile`, `staff/services/quick-update`, `staff/zones`)

    private var localDraftKey: String {
        "staff_partner_onboarding_draft_\(StaffSessionStore.shared.userId)"
    }

    private func saveLocalDraft() {
        let draft: [String: Any] = [
            "current_step": currentStep,
            "party_type": partyType,
            "company_name": companyName,
            "trade_license_no": tradeLicenseNo,
            "designation": designation,
            "gender_served": genderServed,
            "specialties": Array(selectedCategories).sorted(),
            "first_service_name": firstServiceName,
            "first_service_price": firstServicePrice,
            "first_service_duration": firstServiceDuration,
            "bio": bio,
            "experience_years": experienceYears,
            "home_service_enabled": homeServiceEnabled,
            "salon_visit_enabled": salonVisitEnabled,
            "selected_emirate": selectedEmirate,
            "selected_zone_ids": Array(selectedZoneIds).sorted(),
            "radius_km": radiusKm,
            "enable_default_hours": enableDefaultHours,
            "working_start_hour": workingStartHour,
            "working_end_hour": workingEndHour,
            "emirates_id_ref": emiratesIdRef,
            "team_size": teamSize,
            "onboarding_complete": onboardingComplete
        ]
        UserDefaults.standard.set(draft, forKey: localDraftKey)
    }

    private func restoreLocalDraft() {
        guard let draft = UserDefaults.standard.dictionary(forKey: localDraftKey) else { return }
        if let step = draft["current_step"] as? Int, (1...3).contains(step) { currentStep = step }
        if let pt = draft["party_type"] as? String, !pt.isEmpty { partyType = pt }
        if let cn = draft["company_name"] as? String { companyName = cn }
        if let tl = draft["trade_license_no"] as? String { tradeLicenseNo = tl }
        if let des = draft["designation"] as? String { designation = des }
        if let gs = draft["gender_served"] as? String, ["female", "male", "both"].contains(gs) { genderServed = gs }
        if let specs = draft["specialties"] as? [String] { selectedCategories = Set(specs) }
        if let fsn = draft["first_service_name"] as? String { firstServiceName = fsn }
        if let fsp = draft["first_service_price"] as? String { firstServicePrice = fsp }
        if let fsd = draft["first_service_duration"] as? Int, fsd > 0 { firstServiceDuration = fsd }
        if let b = draft["bio"] as? String { bio = b }
        if let exp = draft["experience_years"] as? String { experienceYears = exp }
        if let hs = draft["home_service_enabled"] as? Bool { homeServiceEnabled = hs }
        if let sv = draft["salon_visit_enabled"] as? Bool { salonVisitEnabled = sv }
        if let em = draft["selected_emirate"] as? String, !em.isEmpty { selectedEmirate = em }
        if let zids = draft["selected_zone_ids"] as? [Int] { selectedZoneIds = Set(zids) }
        if let rad = draft["radius_km"] as? Double { radiusKm = min(65, max(3, rad)) }
        if let edh = draft["enable_default_hours"] as? Bool { enableDefaultHours = edh }
        if let ws = draft["working_start_hour"] as? String, !ws.isEmpty { workingStartHour = ws }
        if let we = draft["working_end_hour"] as? String, !we.isEmpty { workingEndHour = we }
        if let eid = draft["emirates_id_ref"] as? String { emiratesIdRef = eid }
        if let ts = draft["team_size"] as? Int, ts > 0 { teamSize = ts }
        if let oc = draft["onboarding_complete"] as? Bool { onboardingComplete = oc }
    }

    private func loadWizardState() async {
        isLoading = true
        errorBanner = nil
        defer { isLoading = false }

        restoreLocalDraft()

        let uid = StaffSessionStore.shared.userId
        do {
            let res = try await StaffAPIClient.shared.get("staff/profile", query: ["user_id": "\(uid)"])
            let root = res.dict("data") ?? res.dict("staff") ?? res

            let pt = root.string("account_mode", fallback: root.string("party_type", fallback: partyType))
            if !pt.isEmpty { partyType = pt }

            let srvStep = root.int("onboarding_step", fallback: currentStep)
            if (1...3).contains(srvStep) { currentStep = srvStep }
            if root["onboarding_complete"] != nil {
                onboardingComplete = root.bool("onboarding_complete")
            }

            let biz = root.string("business_name", fallback: root.string("company_name", fallback: root.string("salon_name")))
            if !biz.isEmpty { companyName = biz }
            let tl = root.string("trade_license_no")
            if !tl.isEmpty { tradeLicenseNo = tl }
            let eid = root.string("emirates_id_ref", fallback: root.string("emirates_id"))
            if !eid.isEmpty { emiratesIdRef = eid }
            let des = root.string("designation", fallback: root.string("sub_title"))
            if !des.isEmpty { designation = des }
            let srvBio = root.string("bio", fallback: root.string("about"))
            if !srvBio.isEmpty { bio = srvBio }
            let srvExp = root.string("experience_years", fallback: root.string("experience"))
            if !srvExp.isEmpty { experienceYears = srvExp }
            let srvCity = root.string("city", fallback: root.string("emirate"))
            if !srvCity.isEmpty { selectedEmirate = srvCity }

            if root["home_service_enabled"] != nil {
                homeServiceEnabled = root.bool("home_service_enabled", fallback: true)
            }
            if root["salon_visit_enabled"] != nil {
                salonVisitEnabled = root.bool("salon_visit_enabled", fallback: false)
            }

            let g = root.string("gender_served", fallback: root.string("gender_scope", fallback: genderServed))
            if ["female", "male", "both"].contains(g) { genderServed = g }

            let rad = root.double("service_radius_km", fallback: radiusKm)
            radiusKm = min(65, max(3, rad))

            if root["has_kyc_docs"] != nil { hasKycDocs = root.bool("has_kyc_docs") }
            let kyc = root.string("kyc_status")
            if !kyc.isEmpty { kycStatus = kyc }
            agencyTeamCount = root.int("agency_team_count", fallback: agencyTeamCount)
            let srvTeamSize = root.int("team_size", fallback: max(1, agencyTeamCount))
            teamSize = max(1, min(50, srvTeamSize))

            if let specArr = root["specialties"] as? [String], !specArr.isEmpty {
                selectedCategories = Set(specArr.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
            } else {
                let specStr = root.string("specialties", fallback: root.string("categories_interest"))
                if !specStr.isEmpty {
                    selectedCategories = Set(
                        specStr.split(separator: ",")
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                    )
                }
            }

            let cats = root.dictArray("available_categories").compactMap { item -> StaffOnboardingCategoryItem? in
                let title = item.string("title", fallback: item.string("name"))
                guard !title.isEmpty, StaffBeautyCatalog.isBeautyOnly(title) else { return nil }
                return StaffOnboardingCategoryItem(id: item.int("id"), title: title)
            }
            if !cats.isEmpty { availableCategories = cats }
        } catch {
            errorBanner = (error as? StaffApiError)?.message ?? "Could not load live partner profile. Showing local draft."
        }

        do {
            let zRes = try await StaffAPIClient.shared.get("staff/zones")
            let root = zRes.dict("data") ?? zRes
            let srvRad = root.double("service_radius_km", fallback: zRes.double("service_radius_km", fallback: -1))
            if srvRad >= 3 && srvRad <= 65 { radiusKm = srvRad }
            let raw = root.dictArray("zones").isEmpty ? zRes.dictArray("zones") : root.dictArray("zones")
            availableZones = raw.compactMap { item in
                let zid = item.int("id", fallback: item.int("zone_id"))
                let name = item.string("name", fallback: item.string("title"))
                guard zid > 0, !name.isEmpty else { return nil }
                if item.bool("selected") || item.bool("active") || item.bool("is_assigned") {
                    selectedZoneIds.insert(zid)
                }
                return StaffOnboardingZoneItem(id: zid, name: name, emirate: item.string("emirate", fallback: item.string("city")))
            }
        } catch {
            if errorBanner == nil {
                errorBanner = (error as? StaffApiError)?.message ?? "Could not load UAE service zones. Please check connection."
            }
        }
    }

    private func buildProfilePayload(step: Int, goLive: Bool) -> [String: Any] {
        let cleanBusiness = companyName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDesignation = designation.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBio = bio.trimmingCharacters(in: .whitespacesAndNewlines)
        let specsList = Array(selectedCategories).sorted()
        let specsJoined = specsList.joined(separator: ", ")
        let clampedRadius = min(65, max(3, Int(radiusKm.rounded())))

        var body: [String: Any] = [
            "user_id": StaffSessionStore.shared.userId,
            "business_name": cleanBusiness.isEmpty ? (StaffSessionStore.shared.name.isEmpty ? cleanDesignation : StaffSessionStore.shared.name) : cleanBusiness,
            "company_name": cleanBusiness,
            "account_mode": partyType,
            "party_type": partyType,
            "city": selectedEmirate,
            "emirate": selectedEmirate,
            "bio": cleanBio,
            "experience_years": experienceYears.trimmingCharacters(in: .whitespacesAndNewlines),
            "specialties": specsJoined.isEmpty ? cleanDesignation : specsJoined,
            "categories_interest": specsJoined,
            "designation": cleanDesignation,
            "gender_served": genderServed,
            "gender_scope": genderServed,
            "home_service_enabled": homeServiceEnabled,
            "salon_visit_enabled": salonVisitEnabled,
            "trade_license_no": tradeLicenseNo.trimmingCharacters(in: .whitespacesAndNewlines),
            "emirates_id_ref": emiratesIdRef.trimmingCharacters(in: .whitespacesAndNewlines),
            "service_radius_km": clampedRadius,
            "enable_default_hours": enableDefaultHours,
            "working_hours_start": workingStartHour,
            "working_hours_end": workingEndHour,
            "team_size": teamSize,
            "onboarding_step": step
        ]
        if goLive {
            body["go_live"] = true
            body["onboarding_complete"] = true
        }
        return body
    }

    private func syncStarterServiceIfEntered() async throws {
        let svcName = firstServiceName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !svcName.isEmpty else { return }
        let svcPrice = Double(firstServicePrice.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0.0
        _ = try await StaffAPIClient.shared.post("staff/services/quick-update", body: [
            "name": svcName,
            "title": svcName,
            "price": svcPrice,
            "duration": firstServiceDuration,
            "active": 1,
            "category": selectedCategories.first ?? designation
        ])
    }

    private func saveStep1() async {
        errorBanner = nil
        statusBanner = nil
        if partyType == "agency" && companyName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errorBanner = "Please enter your Salon or Agency legal name."
            return
        }
        if partyType == "freelancer" && designation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errorBanner = "Please enter or select your main beauty specialty."
            return
        }

        saveLocalDraft()
        isSubmitting = true
        defer { isSubmitting = false }

        do {
            let res = try await StaffAPIClient.shared.post("staff/profile", body: buildProfilePayload(step: 2, goLive: false))
            try await syncStarterServiceIfEntered()
            currentStep = 2
            saveLocalDraft()
            statusBanner = res.string("message", fallback: "Step 1 saved to profile! Choose your UAE coverage zones.")
        } catch {
            errorBanner = (error as? StaffApiError)?.message ?? "Could not save Step 1. Please check connection."
        }
    }

    private func saveStep2() async {
        errorBanner = nil
        statusBanner = nil
        saveLocalDraft()
        isSubmitting = true
        defer { isSubmitting = false }

        let clampedRadius = min(65, max(3, Int(radiusKm.rounded())))
        do {
            _ = try await StaffAPIClient.shared.post("staff/profile", body: buildProfilePayload(step: 3, goLive: false))
            let zRes = try await StaffAPIClient.shared.post("staff/zones", body: [
                "emirate": selectedEmirate,
                "zone_ids": Array(selectedZoneIds).sorted(),
                "service_radius_km": clampedRadius,
                "enable_default_hours": enableDefaultHours,
                "working_hours_start": workingStartHour,
                "working_hours_end": workingEndHour
            ])
            currentStep = 3
            saveLocalDraft()
            statusBanner = zRes.string("message", fallback: "Coverage zones & working hours saved!")
        } catch {
            errorBanner = (error as? StaffApiError)?.message ?? "Could not save coverage settings. Please check connection."
        }
    }

    private func saveAndGoLive() async {
        errorBanner = nil
        statusBanner = nil
        saveLocalDraft()
        isSubmitting = true
        defer { isSubmitting = false }

        let clampedRadius = min(65, max(3, Int(radiusKm.rounded())))
        do {
            let res = try await StaffAPIClient.shared.post("staff/profile", body: buildProfilePayload(step: 3, goLive: true))
            _ = try await StaffAPIClient.shared.post("staff/zones", body: [
                "emirate": selectedEmirate,
                "zone_ids": Array(selectedZoneIds).sorted(),
                "service_radius_km": clampedRadius
            ])
            try await syncStarterServiceIfEntered()
            onboardingComplete = true
            saveLocalDraft()
            statusBanner = res.string("message", fallback: "Partner profile saved! Your storefront setup is complete.")
            onCompleted?()
        } catch {
            errorBanner = (error as? StaffApiError)?.message ?? "Could not complete Go Live setup. Please retry."
        }
    }
}
