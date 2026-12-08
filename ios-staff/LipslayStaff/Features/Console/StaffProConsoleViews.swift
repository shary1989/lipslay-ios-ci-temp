import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit

typealias StaffTimeSlotsManageView = StaffScheduleHubView
typealias StaffGalleryManageView = StaffPortfolioGridView
typealias StaffProductsManageView = StaffProductsShopView

// MARK: - 1. Storefront Readiness Checklist Sheet (`/staff/storefront-status` + `/staff/online`)

struct StaffStorefrontChecklistSheet: View {
    @Environment(\.dismiss) private var dismiss
    let completenessPercent: Int

    init(completenessPercent: Int = 85) {
        self.completenessPercent = completenessPercent
    }

    @State private var statusPayload: [String: Any] = [:]
    @State private var isLoading = true
    @State private var isGoingOnline = false
    @State private var toastMessage: String?

    private var livePercent: Int {
        let p = statusPayload.int("completeness_percent", fallback: statusPayload.int("completeness", fallback: completenessPercent))
        return max(0, min(100, p))
    }

    private var isReady: Bool {
        statusPayload.bool("ready", fallback: livePercent >= 80)
    }

    private var missingItems: [String] {
        if let arr = statusPayload["missing_items"] as? [String], !arr.isEmpty {
            return arr
        }
        return statusPayload.dictArray("missing_items")
            .map { $0.string("label", fallback: $0.string("title")) }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("STOREFRONT READINESS")
                                .font(.system(size: 10, weight: .heavy))
                                .tracking(1.1)
                                .foregroundStyle(StaffTheme.gold)
                            Spacer()
                            Text("\(livePercent)% Complete")
                                .font(.caption.weight(.black))
                                .foregroundStyle(isReady ? StaffTheme.emerald : StaffTheme.gold)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(StaffTheme.surfaceElevated)
                                Capsule()
                                    .fill(isReady ? StaffTheme.emerald : StaffTheme.gold)
                                    .frame(width: geo.size.width * CGFloat(Double(livePercent) / 100.0))
                            }
                        }
                        .frame(height: 8)

                        Text(isReady
                             ? "Your specialist storefront meets Lipslay's live UAE booking standards."
                             : "Complete the remaining items below to rank higher and accept instant bookings.")
                            .font(.caption)
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                    .padding(16)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))

                    if let msg = toastMessage {
                        Text(msg)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(StaffTheme.emerald.opacity(0.85))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }

                    if !missingItems.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("ACTION ITEMS NEEDED")
                                .font(.system(size: 10, weight: .heavy))
                                .foregroundStyle(StaffTheme.rose)
                            ForEach(missingItems, id: \.self) { item in
                                HStack(spacing: 10) {
                                    Image(systemName: "exclamationmark.circle.fill")
                                        .foregroundStyle(StaffTheme.gold)
                                    Text(item)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(StaffTheme.ink)
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(StaffTheme.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }

                    VStack(spacing: 10) {
                        checklistRow("Profile Photo & Specialist Bio", done: statusPayload.bool("has_profile", fallback: true))
                        checklistRow("Active Beauty Services & AED Pricing", done: statusPayload.bool("has_services", fallback: true))
                        checklistRow("7 UAE Emirates Coverage Zones", done: statusPayload.bool("has_zones", fallback: true))
                        checklistRow("Weekly Working Hours & Seat Capacity", done: statusPayload.bool("has_schedule", fallback: livePercent >= 75))
                        checklistRow("Emirates ID / DED Trade License KYC", done: statusPayload.bool("has_kyc", fallback: livePercent >= 90))
                    }

                    NavigationLink(destination: StaffPartnerOnboardingWizardView()) {
                        HStack(spacing: 12) {
                            Image(systemName: "wand.and.stars")
                                .font(.title3)
                                .foregroundStyle(.black)
                                .frame(width: 40, height: 40)
                                .background(StaffTheme.gold)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("3-Step Partner Onboarding")
                                    .font(.subheadline.weight(.heavy))
                                    .foregroundStyle(StaffTheme.ink)
                                Text("Guided setup for services, UAE coverage & KYC readiness")
                                    .font(.caption2)
                                    .foregroundStyle(StaffTheme.textMuted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(StaffTheme.gold)
                        }
                        .padding(14)
                        .background(StaffTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(StaffTheme.gold.opacity(0.5), lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    Button {
                        Task {
                            isGoingOnline = true
                            let r1 = try? await StaffAPIClient.shared.post("staff/online", body: ["is_online": true, "online": 1])
                            isGoingOnline = false
                            if r1 != nil {
                                StaffSessionStore.shared.isOnline = true
                                StaffLocationTracker.shared.setDutyStatus(isOnlineOrOnShift: true)
                                toastMessage = "Storefront is now LIVE across Lipslay UAE!"
                            } else {
                                toastMessage = "Could not connect to server right now. Please try again."
                            }
                        }
                    } label: {
                        HStack {
                            Spacer()
                            if isGoingOnline {
                                ProgressView().tint(.white)
                            } else {
                                Label("Go Online & Accept Instant Bookings", systemImage: "bolt.horizontal.circle.fill")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.white)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 14)
                        .background(StaffTheme.emerald)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .disabled(isGoingOnline)
                }
                .padding(16)
            }
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationTitle("Storefront Checklist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                isLoading = true
                if let res = try? await StaffAPIClient.shared.get("staff/storefront-status") {
                    statusPayload = res.dict("data") ?? res
                }
                isLoading = false
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func checklistRow(_ title: String, done: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle.dashed")
                .font(.title3)
                .foregroundStyle(done ? StaffTheme.emerald : StaffTheme.gold)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(StaffTheme.ink)
            Spacer()
            Text(done ? "Ready" : "Pending")
                .font(.caption2.weight(.bold))
                .foregroundStyle(done ? StaffTheme.emerald : StaffTheme.gold)
        }
        .padding(12)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - 2. Read-Only Performance Milestone Tracker Card & Sheet

struct StaffPerformanceBonusCard: View {
    init() {}

    @State private var bonusData: [String: Any] = [:]
    @State private var showSheet = false

    private var activeTierName: String {
        bonusData.string("active_tier_name", fallback: bonusData.dict("active")?.string("name", fallback: "") ?? "")
    }

    private var headlineReward: Double {
        bonusData.double("max_reward", fallback: bonusData.double("bonus_amount"))
    }

    var body: some View {
        Button {
            showSheet = true
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(StaffTheme.gold.opacity(0.2))
                            .frame(width: 40, height: 40)
                        Image(systemName: "trophy.fill")
                            .font(.headline)
                            .foregroundStyle(StaffTheme.gold)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("PERFORMANCE MILESTONES")
                                .font(.system(size: 10, weight: .black))
                                .tracking(1.0)
                                .foregroundStyle(StaffTheme.gold)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            if !activeTierName.isEmpty {
                                Text(activeTierName.uppercased())
                                    .font(.system(size: 9, weight: .heavy))
                                    .foregroundStyle(.black)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(StaffTheme.emerald)
                                    .clipShape(Capsule())
                            }
                        }
                        Text(headlineReward > 0
                             ? "Earn up to AED \(Int(headlineReward)) Milestone Bonus"
                             : "Monthly Performance Milestone Tracker")
                            .font(.subheadline.weight(.heavy))
                            .foregroundStyle(StaffTheme.ink)
                    }
                    Spacer()
                    Image(systemName: "chevron.right.circle.fill")
                        .font(.title3)
                        .foregroundStyle(StaffTheme.gold)
                }

                let completed = bonusData.int("completed_orders", fallback: bonusData.dict("active")?.int("completed_orders") ?? 0)
                let target = max(1, bonusData.int("target_orders", fallback: bonusData.dict("active")?.int("target_orders") ?? 20))
                if !activeTierName.isEmpty || completed > 0 {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("\(completed) / \(target) Completed Jobs")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(StaffTheme.ink)
                            Spacer()
                            Text("\(min(100, Int((Double(completed) / Double(target)) * 100)))%")
                                .font(.caption2.weight(.black))
                                .foregroundStyle(StaffTheme.emerald)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(StaffTheme.surfaceElevated)
                                Capsule()
                                    .fill(StaffTheme.emerald)
                                    .frame(width: geo.size.width * min(1.0, CGFloat(completed) / CGFloat(target)))
                            }
                        }
                        .frame(height: 6)
                    }
                } else {
                    Text("Track monthly booking milestones & automatic wallet performance rewards.")
                        .font(.caption2)
                        .foregroundStyle(StaffTheme.textMuted)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(15)
            .background(
                LinearGradient(
                    colors: [StaffTheme.gold.opacity(0.14), StaffTheme.surface],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.gold.opacity(0.55), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showSheet) {
            StaffPerformanceBonusSheet {
                Task { await loadSummary() }
            }
        }
        .task {
            await loadSummary()
        }
    }

    private func loadSummary() async {
        if let res = try? await StaffAPIClient.shared.get("staff/performance-bonus") {
            bonusData = res.dict("data") ?? res
        } else if let res = try? await StaffAPIClient.shared.get("getPerformanceBonus") {
            bonusData = res.dict("data") ?? res
        }
    }
}

struct StaffPerformanceBonusSheet: View {
    @Environment(\.dismiss) private var dismiss
    var onUpdated: (() -> Void)? = nil

    @State private var tiers: [[String: Any]] = []
    @State private var activeChallenge: [String: Any]?
    @State private var completedOrdersCount: Int = 0
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let active = activeChallenge, !active.isEmpty {
                        let done = active.int("completed_orders", fallback: completedOrdersCount)
                        let target = max(1, active.int("target_orders", fallback: 20))
                        let pct = min(1.0, Double(done) / Double(target))
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("CURRENT MILESTONE PROGRESS")
                                    .font(.system(size: 10, weight: .heavy))
                                    .foregroundStyle(StaffTheme.emerald)
                                Spacer()
                                Text("\(Int(pct * 100))%")
                                    .font(.caption.weight(.black))
                                    .foregroundStyle(StaffTheme.emerald)
                            }
                            Text(active.string("name", fallback: "Active Performance Milestone"))
                                .font(.headline.weight(.heavy))
                                .foregroundStyle(StaffTheme.ink)
                            Text("Progress: \(done) of \(target) completed orders • Milestone Bonus AED \(String(format: "%.0f", active.double("bonus_reward")))")
                                .font(.caption)
                                .foregroundStyle(StaffTheme.gold)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(StaffTheme.surfaceElevated)
                                    Capsule()
                                        .fill(StaffTheme.emerald)
                                        .frame(width: geo.size.width * CGFloat(pct))
                                }
                            }
                            .frame(height: 8)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(StaffTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.emerald.opacity(0.6), lineWidth: 1))
                    }

                    Text("Performance Milestone Tracker")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)

                    if isLoading {
                        HStack {
                            Spacer()
                            ProgressView().tint(StaffTheme.gold).padding(.vertical, 32)
                            Spacer()
                        }
                    } else if tiers.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "rosette")
                                .font(.system(size: 36))
                                .foregroundStyle(StaffTheme.gold)
                            Text("Milestones Tracked Automatically")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(StaffTheme.ink)
                            Text("Completed UAE bookings automatically count toward monthly performance bonus milestones with zero sign-up or entry fees.")
                                .font(.caption)
                                .foregroundStyle(StaffTheme.textMuted)
                                .multilineTextAlignment(.center)
                        }
                        .padding(20)
                        .frame(maxWidth: .infinity)
                        .background(StaffTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))
                    } else {
                        ForEach(Array(tiers.enumerated()), id: \.offset) { _, tier in
                            let name = tier.string("name", fallback: tier.string("title", fallback: "Performance Milestone"))
                            let reward = tier.double("bonus_reward", fallback: tier.double("reward_amount"))
                            let target = max(1, tier.int("target_orders", fallback: tier.int("orders_required", fallback: 15)))
                            let done = max(completedOrdersCount, tier.int("completed_orders"))
                            let days = tier.int("days", fallback: 30)
                            let unlocked = done >= target
                            let pct = min(1.0, Double(done) / Double(target))

                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(name)
                                            .font(.subheadline.weight(.heavy))
                                            .foregroundStyle(StaffTheme.ink)
                                        Text("Complete \(target) jobs in \(days) days")
                                            .font(.caption)
                                            .foregroundStyle(StaffTheme.textMuted)
                                    }
                                    Spacer()
                                    VStack(alignment: .trailing, spacing: 4) {
                                        if reward > 0 {
                                            Text("BONUS AED \(Int(reward))")
                                                .font(.subheadline.weight(.black))
                                                .foregroundStyle(StaffTheme.emerald)
                                        }
                                        Text(unlocked ? "UNLOCKED" : "\(done)/\(target) JOBS")
                                            .font(.system(size: 9.5, weight: .black))
                                            .foregroundStyle(unlocked ? .black : StaffTheme.gold)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(unlocked ? StaffTheme.emerald : StaffTheme.gold.opacity(0.16))
                                            .clipShape(Capsule())
                                    }
                                }

                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(StaffTheme.surfaceElevated)
                                        Capsule()
                                            .fill(unlocked ? StaffTheme.emerald : StaffTheme.gold)
                                            .frame(width: geo.size.width * CGFloat(pct))
                                    }
                                }
                                .frame(height: 6)
                            }
                            .padding(16)
                            .background(StaffTheme.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                            .overlay(RoundedRectangle(cornerRadius: 16).stroke(unlocked ? StaffTheme.emerald.opacity(0.55) : StaffTheme.border, lineWidth: 1))
                        }
                    }
                }
                .padding(16)
            }
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationTitle("Performance Milestones")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                await loadBonusTiers()
                onUpdated?()
            }
        }
    }

    private func loadBonusTiers() async {
        isLoading = true
        defer { isLoading = false }
        if let res = try? await StaffAPIClient.shared.get("staff/performance-bonus") {
            let root = res.dict("data") ?? res
            let list = root.dictArray("tiers").isEmpty ? root.dictArray("packages") : root.dictArray("tiers")
            tiers = list
            activeChallenge = root.dict("active") ?? root.dict("active_challenge")
            completedOrdersCount = root.int("completed_orders", fallback: activeChallenge?.int("completed_orders") ?? 0)
        } else if let res = try? await StaffAPIClient.shared.get("getPerformanceBonus") {
            let list = res.dictArray("data").isEmpty ? res.dictArray("tiers") : res.dictArray("data")
            tiers = list
            completedOrdersCount = res.int("completed_orders")
        }
    }
}

// MARK: - 3. 4-Tab Salon & Beauty Services Manager (`Active | Global Catalog | Categories | Custom`, LOCK-145 + LOCK-153)

struct StaffServicesManageView: View {
    init() {}

    @State private var selectedTab = "Active" // "Active", "Catalog", "Categories", "Custom"
    @State private var catalogServices: [[String: Any]] = []
    @State private var selectedCatalogIds: Set<Int> = []
    @State private var customServices: [[String: Any]] = []
    @State private var isServicesLocked = false
    @State private var designation = ""
    @State private var subTitle = ""
    @State private var searchText = ""
    @State private var selectedCategoryFilter = ""
    @State private var isLoading = true
    @State private var isSavingCatalog = false
    @State private var editingCatalogService: [String: Any]?
    @State private var showAddCustomSheet = false
    @State private var editingCustomService: [String: Any]?
    @State private var statusBanner: String?

    // Strictly Beauty, Salon, Spa, Bridal, Nails, Makeup, Lashes, Skincare & Grooming only (LOCK-145)
    private var beautyCatalogServices: [[String: Any]] {
        catalogServices.filter { StaffBeautyCatalog.isBeautyService($0) }
    }

    private var activeServicesList: [[String: Any]] {
        beautyCatalogServices.filter {
            let sid = $0.int("id", fallback: $0.int("service_id"))
            return selectedCatalogIds.contains(sid)
        }
    }

    private var groupedCategories: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for item in beautyCatalogServices {
            let cat = item.string("category_name", fallback: item.string("category", fallback: "Salon & Beauty"))
            counts[cat, default: 0] += 1
        }
        return counts.map { ($0.key, $0.value) }.sorted { $0.name < $1.name }
    }

    private var filteredCatalog: [[String: Any]] {
        beautyCatalogServices.filter { item in
            if !selectedCategoryFilter.isEmpty {
                let cat = item.string("category_name", fallback: item.string("category", fallback: "Salon & Beauty"))
                if cat != selectedCategoryFilter { return false }
            }
            if searchText.trimmingCharacters(in: .whitespaces).isEmpty { return true }
            return item.string("name", fallback: item.string("title")).localizedCaseInsensitiveContains(searchText) ||
                item.string("category_name").localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if isServicesLocked {
                HStack(spacing: 8) {
                    Image(systemName: "lock.shield.fill")
                        .foregroundStyle(StaffTheme.gold)
                    Text("Catalog selections are locked by Admin Compliance. You can still adjust pricing & duration via Quick Edit.")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                    Spacer()
                }
                .padding(10)
                .background(Color(hex: 0x3A250A))
            }

            // 4 Sub-Tabs: Active | Global Catalog | Categories | Custom
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    serviceTabPill(id: "Active", label: "Active (\(activeServicesList.count))")
                    serviceTabPill(id: "Catalog", label: "Global Catalog (\(beautyCatalogServices.count))")
                    serviceTabPill(id: "Categories", label: "Categories (\(groupedCategories.count))")
                    serviceTabPill(id: "Custom", label: "Custom (\(customServices.count))")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }

            if let banner = statusBanner {
                Text(banner)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(10)
                    .frame(maxWidth: .infinity)
                    .background(StaffTheme.emerald.opacity(0.9))
            }

            if isLoading {
                Spacer()
                ProgressView().tint(StaffTheme.rose)
                Spacer()
            } else if selectedTab == "Categories" {
                List {
                    ForEach(groupedCategories, id: \.name) { group in
                        Button {
                            selectedCategoryFilter = group.name
                            selectedTab = "Catalog"
                        } label: {
                            HStack {
                                Image(systemName: "sparkles")
                                    .foregroundStyle(StaffTheme.gold)
                                Text(group.name)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(StaffTheme.ink)
                                Spacer()
                                Text("\(group.count) services")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(StaffTheme.gold)
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(StaffTheme.textMuted)
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowBackground(StaffTheme.surface)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            } else if selectedTab == "Active" || selectedTab == "Catalog" {
                VStack(spacing: 10) {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            TextField("Specialist Designation (e.g. Senior Hair Stylist)", text: $designation)
                                .font(.caption)
                                .padding(10)
                                .background(StaffTheme.surface)
                                .foregroundStyle(StaffTheme.ink)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            TextField("Tagline / Subtitle", text: $subTitle)
                                .font(.caption)
                                .padding(10)
                                .background(StaffTheme.surface)
                                .foregroundStyle(StaffTheme.ink)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass").foregroundStyle(StaffTheme.textMuted)
                            TextField("Search beauty, hair, nails, bridal services...", text: $searchText)
                                .font(.caption)
                                .foregroundStyle(StaffTheme.ink)
                            if !selectedCategoryFilter.isEmpty {
                                Button {
                                    selectedCategoryFilter = ""
                                } label: {
                                    Text("\(selectedCategoryFilter) ✕")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.black)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(StaffTheme.gold)
                                        .clipShape(Capsule())
                                }
                            }
                        }
                        .padding(10)
                        .background(StaffTheme.surface)
                        .clipShape(Capsule())
                    }
                    .padding(.horizontal, 16)

                    let sourceList = selectedTab == "Active" ? activeServicesList : filteredCatalog
                    List {
                        ForEach(Array(sourceList.enumerated()), id: \.offset) { _, s in
                            let sid = s.int("id", fallback: s.int("service_id"))
                            let isSelected = selectedCatalogIds.contains(sid)
                            let name = s.string("name", fallback: s.string("title", fallback: "Beauty Service"))
                            let price = s.string("price", fallback: "0")
                            let duration = s.string("duration", fallback: "45")
                            let catName = s.string("category_name", fallback: s.string("category"))

                            HStack(spacing: 12) {
                                Button {
                                    guard !isServicesLocked else {
                                        statusBanner = "Services are currently locked by admin review."
                                        return
                                    }
                                    if isSelected { selectedCatalogIds.remove(sid) }
                                    else if sid > 0 { selectedCatalogIds.insert(sid) }
                                } label: {
                                    Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                                        .font(.title3)
                                        .foregroundStyle(isSelected ? StaffTheme.emerald : StaffTheme.textMuted)
                                }
                                .buttonStyle(.plain)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(name)
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(StaffTheme.ink)
                                    Text("AED \(price) • \(duration) mins\(catName.isEmpty ? "" : " • \(catName)")")
                                        .font(.caption)
                                        .foregroundStyle(StaffTheme.gold)
                                }
                                Spacer()
                                Button {
                                    editingCatalogService = s
                                } label: {
                                    Image(systemName: "slider.horizontal.3")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(StaffTheme.ink)
                                        .padding(8)
                                        .background(StaffTheme.surfaceElevated)
                                        .clipShape(Circle())
                                }
                                .buttonStyle(.plain)
                            }
                            .listRowBackground(StaffTheme.surface)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)

                    if !isServicesLocked {
                        Button {
                            Task { await saveCatalogSelections() }
                        } label: {
                            Text(isSavingCatalog ? "Saving Catalog..." : "Save Selected Services (\(selectedCatalogIds.count))")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(StaffTheme.rose)
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .disabled(isSavingCatalog)
                        .padding(16)
                    }
                }
            } else {
                List {
                    ForEach(Array(customServices.enumerated()), id: \.offset) { _, cs in
                        let cid = cs.int("id")
                        let name = cs.string("name", fallback: cs.string("title", fallback: "Custom Beauty Service"))
                        let price = cs.string("price", fallback: "0")
                        let duration = cs.string("duration", fallback: "45")
                        let optsCount = cs.dictArray("options").count

                        HStack(spacing: 12) {
                            StaffAvatarView(url: cs.string("image"), name: name, size: 44)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(name)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(StaffTheme.ink)
                                Text("AED \(price) • \(duration) mins\(optsCount > 0 ? " • \(optsCount) variants" : "")")
                                    .font(.caption)
                                    .foregroundStyle(StaffTheme.gold)
                            }
                            Spacer()
                            Button {
                                editingCustomService = cs
                            } label: {
                                Image(systemName: "pencil")
                                    .foregroundStyle(StaffTheme.gold)
                                    .padding(8)
                            }
                            .buttonStyle(.plain)

                            if !isServicesLocked {
                                Button(role: .destructive) {
                                    Task { await deleteCustomService(id: cid) }
                                } label: {
                                    Image(systemName: "trash")
                                        .foregroundStyle(.red)
                                        .padding(8)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .listRowBackground(StaffTheme.surface)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .background(StaffTheme.background.ignoresSafeArea())
        .navigationTitle("Services & Pricing")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !isServicesLocked {
                    Button {
                        showAddCustomSheet = true
                    } label: {
                        Label("Add Custom", systemImage: "plus.circle.fill")
                            .foregroundStyle(StaffTheme.gold)
                    }
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { editingCatalogService != nil },
            set: { if !$0 { editingCatalogService = nil } }
        )) {
            if let svc = editingCatalogService {
                StaffQuickEditServiceSheet(service: svc) {
                    editingCatalogService = nil
                    Task { await loadAllServices() }
                }
            }
        }
        .sheet(isPresented: $showAddCustomSheet) {
            StaffAddCustomServiceSheet(existingService: nil) {
                Task { await loadAllServices() }
            }
        }
        .sheet(isPresented: Binding(
            get: { editingCustomService != nil },
            set: { if !$0 { editingCustomService = nil } }
        )) {
            if let existing = editingCustomService {
                StaffAddCustomServiceSheet(existingService: existing) {
                    editingCustomService = nil
                    Task { await loadAllServices() }
                }
            }
        }
        .task {
            await loadAllServices()
        }
    }

    private func serviceTabPill(id: String, label: String) -> some View {
        let active = selectedTab == id
        return Button {
            selectedTab = id
        } label: {
            Text(label)
                .font(.caption.weight(.bold))
                .foregroundStyle(active ? .white : StaffTheme.textMuted)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(active ? StaffTheme.rose : StaffTheme.surface)
                .clipShape(Capsule())
        }
    }

    private func loadAllServices() async {
        isLoading = true
        defer { isLoading = false }

        if let res = try? await StaffAPIClient.shared.get("staff/catalog-services") {
            let root = res.dict("data") ?? res
            isServicesLocked = root.bool("is_services_locked", fallback: res.bool("is_services_locked"))
            let items = root.dictArray("services").isEmpty ? res.dictArray("data") : root.dictArray("services")
            if !items.isEmpty {
                catalogServices = items
            }
            if designation.isEmpty { designation = root.string("designation") }
            if subTitle.isEmpty { subTitle = root.string("sub_title") }

            var ids = Set<Int>()
            if let rawIds = root["selected_ids"] as? [Int] {
                ids.formUnion(rawIds)
            }
            for item in catalogServices {
                let sid = item.int("id", fallback: item.int("service_id"))
                if sid > 0 && (item.bool("selected") || item.bool("is_selected") || item.bool("active")) {
                    ids.insert(sid)
                }
            }
            if !ids.isEmpty { selectedCatalogIds = ids }
        }

        if catalogServices.isEmpty, let res = try? await StaffAPIClient.shared.get("staff/services") {
            catalogServices = res.dictArray("services").isEmpty ? res.dictArray("data") : res.dictArray("services")
            for item in catalogServices {
                let sid = item.int("id", fallback: item.int("service_id"))
                if sid > 0 { selectedCatalogIds.insert(sid) }
            }
        }

        if let customRes = try? await StaffAPIClient.shared.get("staff/custom-services") {
            let rawCustom = customRes.dictArray("services").isEmpty ? customRes.dictArray("data") : customRes.dictArray("services")
            customServices = rawCustom.filter { StaffBeautyCatalog.isBeautyService($0) }
        }
    }

    private func saveCatalogSelections() async {
        isSavingCatalog = true
        defer { isSavingCatalog = false }
        let body: [String: Any] = [
            "service_ids": Array(selectedCatalogIds),
            "designation": designation,
            "sub_title": subTitle
        ]
        if let _ = try? await StaffAPIClient.shared.post("staff/catalog-services", body: body) {
            statusBanner = "Saved \(selectedCatalogIds.count) beauty services & designation!"
        } else {
            statusBanner = "Could not save catalog changes right now."
        }
        await loadAllServices()
    }

    private func deleteCustomService(id: Int) async {
        guard id > 0 else { return }
        _ = try? await StaffAPIClient.shared.post("staff/custom-services/\(id)/delete")
        _ = try? await StaffAPIClient.shared.delete("staff/custom-services/\(id)")
        customServices.removeAll { $0.int("id") == id }
    }
}

struct StaffQuickEditServiceSheet: View {
    @Environment(\.dismiss) private var dismiss
    let service: [String: Any]
    let onSaved: () -> Void
    @State private var price = ""
    @State private var duration = ""
    @State private var isActive = true
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Quick Update Service") {
                    Text(service.string("name", fallback: service.string("title", fallback: "Service")))
                        .font(.headline)
                    TextField("Price (AED)", text: $price)
                        .keyboardType(.decimalPad)
                    TextField("Duration (minutes)", text: $duration)
                        .keyboardType(.numberPad)
                    Toggle("Available for Instant Booking", isOn: $isActive)
                }
                Section {
                    Button {
                        Task {
                            isSaving = true
                            let sid = service.int("id", fallback: service.int("service_id"))
                            let payload: [String: Any] = [
                                "service_id": sid,
                                "id": sid,
                                "price": Double(price) ?? 0,
                                "duration": Int(duration) ?? 45,
                                "active": isActive ? 1 : 0
                            ]
                            _ = try? await StaffAPIClient.shared.post("staff/services/quick-update", body: payload)
                            isSaving = false
                            onSaved()
                            dismiss()
                        }
                    } label: {
                        Text(isSaving ? "Saving..." : "Save Changes")
                            .fontWeight(.bold)
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(isSaving)
                }
            }
            .navigationTitle("Quick Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                price = service.string("price", fallback: "100")
                duration = service.string("duration", fallback: "45")
                isActive = service.bool("active", fallback: true)
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Custom Service Builder (Photo Upload + ServiceOption Variants + LOCK-153 24-Shade Swatch Selector)

struct StaffServiceOptionDraft: Identifiable {
    let id = UUID()
    var title: String
    var priceAED: String
    var durationMins: String
}

struct StaffAddCustomServiceSheet: View {
    @Environment(\.dismiss) private var dismiss
    var existingService: [String: Any]? = nil
    let onSaved: () -> Void

    @State private var name = ""
    @State private var price = ""
    @State private var duration = "45"
    @State private var descriptionText = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var imageData: Data?
    @State private var options: [StaffServiceOptionDraft] = []
    @State private var selectedShadeCodes: Set<String> = []
    @State private var safetyError: String?
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Form {
                if let err = safetyError {
                    Section {
                        Text(err).foregroundStyle(.red).font(.caption.weight(.bold))
                    }
                }

                Section(existingService == nil ? "Create Custom Beauty Service" : "Edit Custom Beauty Service") {
                    TextField("Service Title (e.g. Russian Gel Manicure / Bridal Glow)", text: $name)
                    TextField("Base Price (AED)", text: $price)
                        .keyboardType(.decimalPad)
                    TextField("Duration (minutes)", text: $duration)
                        .keyboardType(.numberPad)
                    TextField("Service Description & Kit Details", text: $descriptionText, axis: .vertical)
                        .lineLimit(3...5)

                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label(imageData == nil ? "Attach Service Cover Photo" : "Service Photo Ready ✓", systemImage: "photo.badge.plus")
                    }
                    .onChange(of: photoItem) { _, newItem in
                        guard let newItem else { return }
                        Task {
                            imageData = try? await newItem.loadTransferable(type: Data.self)
                        }
                    }
                }

                Section("Service Variants / Add-On Options") {
                    ForEach($options) { $opt in
                        VStack(spacing: 6) {
                            TextField("Option Name (e.g. Long Hair / French Tip)", text: $opt.title)
                            HStack {
                                TextField("Price AED", text: $opt.priceAED)
                                    .keyboardType(.decimalPad)
                                TextField("Mins", text: $opt.durationMins)
                                    .keyboardType(.numberPad)
                            }
                        }
                    }
                    .onDelete { offsets in
                        options.remove(atOffsets: offsets)
                    }

                    Button {
                        options.append(StaffServiceOptionDraft(title: "", priceAED: price.isEmpty ? "50" : price, durationMins: "30"))
                    } label: {
                        Label("Add Variant Option", systemImage: "plus.circle.fill")
                    }
                }

                // LOCK-153: 24-Shade Beauty Swatches (Nail / Hair / Lip / Foundation Shades)
                Section("24-Shade Beauty Palette (Optional)") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 10) {
                        ForEach(StaffBeautyCatalog.twentyFourShadeSwatches, id: \.code) { swatch in
                            let chosen = selectedShadeCodes.contains(swatch.code)
                            Button {
                                if chosen { selectedShadeCodes.remove(swatch.code) }
                                else { selectedShadeCodes.insert(swatch.code) }
                            } label: {
                                VStack(spacing: 3) {
                                    Circle()
                                        .fill(Color(hex: swatch.hex))
                                        .frame(width: 30, height: 30)
                                        .overlay(
                                            Circle().stroke(chosen ? StaffTheme.gold : StaffTheme.border, lineWidth: chosen ? 3 : 1)
                                        )
                                    Text(swatch.name.components(separatedBy: " ").first ?? "")
                                        .font(.system(size: 8, weight: .semibold))
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                    if !selectedShadeCodes.isEmpty {
                        Text("\(selectedShadeCodes.count) shade swatches attached to this service.")
                            .font(.caption2)
                            .foregroundStyle(StaffTheme.gold)
                    }
                }

                Section {
                    Button {
                        Task { await saveCustomService() }
                    } label: {
                        Text(isSaving ? "Saving..." : (existingService == nil ? "Create Beauty Service" : "Update Beauty Service"))
                            .fontWeight(.bold)
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || price.isEmpty || isSaving)
                }
            }
            .navigationTitle(existingService == nil ? "New Custom Service" : "Edit Custom Service")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear {
                if let ex = existingService {
                    name = ex.string("name", fallback: ex.string("title"))
                    price = ex.string("price")
                    duration = ex.string("duration", fallback: "45")
                    descriptionText = ex.string("description")
                    for o in ex.dictArray("options") {
                        options.append(
                            StaffServiceOptionDraft(
                                title: o.string("name", fallback: o.string("title")),
                                priceAED: o.string("price", fallback: "0"),
                                durationMins: o.string("duration", fallback: "30")
                            )
                        )
                    }
                    if let shades = ex["shade_codes"] as? [String] {
                        selectedShadeCodes = Set(shades)
                    }
                }
            }
        }
    }

    private func saveCustomService() async {
        if !StaffBeautyCatalog.isBeautyOnly(name + " " + descriptionText) {
            safetyError = "Lipslay Staff exclusively supports Salon, Spa, Beauty, Makeup, Nails, Skincare & Grooming services."
            return
        }
        if let violation = StaffContentSafetyFilter.validatePublicText(name + " " + descriptionText) {
            safetyError = violation
            return
        }
        safetyError = nil
        isSaving = true
        defer { isSaving = false }

        let serializedOptions: [[String: Any]] = options
            .filter { !$0.title.trimmingCharacters(in: .whitespaces).isEmpty }
            .map {
                [
                    "name": $0.title.trimmingCharacters(in: .whitespacesAndNewlines),
                    "price": Double($0.priceAED) ?? 0,
                    "duration": Int($0.durationMins) ?? 30
                ]
            }

        let cid = existingService?.int("id") ?? 0
        let endpoint = cid > 0 ? "staff/custom-services/\(cid)" : "staff/custom-services"

        if let img = imageData {
            var fields: [String: String] = [
                "name": name,
                "title": name,
                "price": price,
                "duration": duration,
                "description": descriptionText,
                "shade_codes": Array(selectedShadeCodes).joined(separator: ",")
            ]
            if let optsData = try? JSONSerialization.data(withJSONObject: serializedOptions),
               let optsJson = String(data: optsData, encoding: .utf8) {
                fields["options_json"] = optsJson
            }
            _ = try? await StaffAPIClient.shared.uploadMultipart(
                endpoint,
                fields: fields,
                fileField: "image",
                fileName: "service_\(Int(Date().timeIntervalSince1970)).jpg",
                mimeType: "image/jpeg",
                fileData: img
            )
        } else {
            let payload: [String: Any] = [
                "name": name,
                "title": name,
                "price": Double(price) ?? 0,
                "duration": Int(duration) ?? 45,
                "description": descriptionText,
                "options": serializedOptions,
                "shade_codes": Array(selectedShadeCodes)
            ]
            _ = try? await StaffAPIClient.shared.post(endpoint, body: payload)
        }
        onSaved()
        dismiss()
    }
}

// MARK: - 4. 7-Emirate UAE Coverage Zones Manager (1,623 Areas + 3–65km Radius + Lock/Request Change)

struct StaffZonesManageView: View {
    init() {}

    @State private var zones: [[String: Any]] = []
    @State private var selectedIds: Set<Int> = []
    @State private var serviceRadiusKm: Double = 15
    @State private var isZonesLocked = false
    @State private var showRequestChangeSheet = false
    @State private var changeReason = ""
    @State private var searchText = ""
    @State private var emirateFilter = "All"
    @State private var customZoneName = ""
    @State private var selectedEmirate = "Dubai"
    @State private var isLoading = true
    @State private var isSaving = false
    @State private var toast: String?

    private let filterEmirates = ["All"] + StaffConfig.uaeEmirates

    private var filteredZones: [[String: Any]] {
        zones.filter { z in
            let city = z.string("emirate", fallback: z.string("city", fallback: "Dubai"))
            if emirateFilter != "All" && !city.localizedCaseInsensitiveContains(emirateFilter) {
                return false
            }
            if searchText.trimmingCharacters(in: .whitespaces).isEmpty { return true }
            let name = z.string("name", fallback: z.string("title"))
            return name.localizedCaseInsensitiveContains(searchText) || city.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            if isZonesLocked {
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill")
                        .foregroundStyle(StaffTheme.gold)
                    Text("Coverage zones are locked after verification.")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button("Request Change") {
                        showRequestChangeSheet = true
                    }
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(StaffTheme.gold)
                    .clipShape(Capsule())
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color(hex: 0x3A250A))
            }

            if let toast {
                Text(toast)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(10)
                    .frame(maxWidth: .infinity)
                    .background(StaffTheme.emerald.opacity(0.9))
            }

            // Service Radius Slider (3–65 km)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Label("Home-Visit Travel Radius", systemImage: "location.circle.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)
                    Spacer()
                    Text("\(Int(serviceRadiusKm)) km")
                        .font(.caption.weight(.black))
                        .foregroundStyle(StaffTheme.gold)
                }
                Slider(value: $serviceRadiusKm, in: 3...65, step: 1)
                    .tint(StaffTheme.rose)
                    .disabled(isZonesLocked)
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)

            // Search + Batch Select / Clear
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                    TextField("Search 1,623 UAE districts & towers...", text: $searchText)
                        .font(.caption)
                        .foregroundStyle(StaffTheme.ink)
                }
                .padding(9)
                .background(StaffTheme.surface)
                .clipShape(Capsule())

                if !isZonesLocked {
                    Button("Select All") {
                        for z in filteredZones {
                            let zid = z.int("id", fallback: z.int("zone_id"))
                            if zid > 0 { selectedIds.insert(zid) }
                        }
                    }
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(StaffTheme.gold)

                    Button("Clear") {
                        for z in filteredZones {
                            let zid = z.int("id", fallback: z.int("zone_id"))
                            selectedIds.remove(zid)
                        }
                    }
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(StaffTheme.rose)
                }
            }
            .padding(.horizontal, 16)

            // 7 UAE Emirate Filter Pills
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(filterEmirates, id: \.self) { em in
                        let active = emirateFilter == em
                        Button {
                            emirateFilter = em
                        } label: {
                            Text(em)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(active ? .black : StaffTheme.ink)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(active ? StaffTheme.gold : StaffTheme.surface)
                                .clipShape(Capsule())
                        }
                    }
                }
                .padding(.horizontal, 16)
            }

            if !isZonesLocked {
                HStack(spacing: 8) {
                    Picker("Emirate", selection: $selectedEmirate) {
                        ForEach(StaffConfig.uaeEmirates, id: \.self) { em in
                            Text(em).tag(em)
                        }
                    }
                    .tint(StaffTheme.gold)

                    TextField("Add custom area (e.g. JBR / Al Reem)", text: $customZoneName)
                        .font(.caption)
                        .padding(9)
                        .background(StaffTheme.surface)
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                    Button {
                        Task { await addCustomZone() }
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                            .foregroundStyle(StaffTheme.gold)
                    }
                    .disabled(customZoneName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(.horizontal, 16)
            }

            if isLoading {
                Spacer()
                ProgressView().tint(StaffTheme.rose)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(Array(filteredZones.enumerated()), id: \.offset) { _, z in
                            let zid = z.int("id", fallback: z.int("zone_id"))
                            let name = z.string("name", fallback: z.string("title", fallback: "UAE Area"))
                            let city = z.string("emirate", fallback: z.string("city", fallback: "UAE"))
                            let active = selectedIds.contains(zid)

                            HStack {
                                Button {
                                    guard !isZonesLocked else {
                                        showRequestChangeSheet = true
                                        return
                                    }
                                    if active { selectedIds.remove(zid) }
                                    else if zid > 0 { selectedIds.insert(zid) }
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: active ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(active ? StaffTheme.emerald : StaffTheme.textMuted)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(name)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(StaffTheme.ink)
                                            Text(city)
                                                .font(.caption2)
                                                .foregroundStyle(StaffTheme.textMuted)
                                        }
                                        Spacer()
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(StaffTheme.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }

            Button {
                if isZonesLocked {
                    showRequestChangeSheet = true
                } else {
                    Task {
                        isSaving = true
                        let res = try? await StaffAPIClient.shared.post("staff/zones", body: [
                            "zone_ids": Array(selectedIds),
                            "service_radius_km": Int(serviceRadiusKm)
                        ])
                        isSaving = false
                        toast = res != nil
                            ? "Saved \(selectedIds.count) active UAE zones (\(Int(serviceRadiusKm)) km radius)!"
                            : "Failed to save coverage zones. Please retry."
                    }
                }
            } label: {
                Text(isZonesLocked
                     ? "Request Coverage Zone Change"
                     : (isSaving ? "Saving Zones..." : "Save Coverage Zones (\(selectedIds.count))"))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(StaffTheme.rose)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            .padding(16)
        }
        .background(StaffTheme.background.ignoresSafeArea())
        .navigationTitle("Service Zones")
        .sheet(isPresented: $showRequestChangeSheet) {
            NavigationStack {
                Form {
                    Section("Request Coverage Zone Update") {
                        Picker("Primary Emirate", selection: $selectedEmirate) {
                            ForEach(StaffConfig.uaeEmirates, id: \.self) { em in
                                Text(em).tag(em)
                            }
                        }
                        TextField("Requested districts & reason for relocation...", text: $changeReason, axis: .vertical)
                            .lineLimit(3...5)
                    }
                    Section {
                        Button("Submit Zone Change Request") {
                            Task {
                                _ = try? await StaffAPIClient.shared.post("staff/zones", body: [
                                    "zone_ids": Array(selectedIds),
                                    "emirate": selectedEmirate,
                                    "reason": changeReason,
                                    "requested_radius_km": Int(serviceRadiusKm),
                                    "service_radius_km": Int(serviceRadiusKm),
                                    "is_change_request": true
                                ])
                                showRequestChangeSheet = false
                                toast = "Zone change request submitted to Lipslay Dispatch!"
                            }
                        }
                        .disabled(changeReason.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                .navigationTitle("Request Zone Change")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Cancel") { showRequestChangeSheet = false }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .task {
            await loadZones()
        }
    }

    private func loadZones() async {
        isLoading = true
        defer { isLoading = false }
        if let res = try? await StaffAPIClient.shared.get("staff/zones") {
            let root = res.dict("data") ?? res
            isZonesLocked = root.bool("is_zones_locked", fallback: res.bool("is_zones_locked"))
            let rad = root.double("service_radius_km", fallback: res.double("service_radius_km", fallback: 15))
            if rad >= 3 && rad <= 65 { serviceRadiusKm = rad }
            let list = root.dictArray("zones").isEmpty ? res.dictArray("data") : root.dictArray("zones")
            zones = list
            for z in list {
                let zid = z.int("id", fallback: z.int("zone_id"))
                if zid > 0 && (z.bool("selected") || z.bool("active") || z.bool("is_assigned")) {
                    selectedIds.insert(zid)
                }
            }
        }
    }

    private func addCustomZone() async {
        let trimmed = customZoneName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        customZoneName = ""
        _ = try? await StaffAPIClient.shared.post("staff/zones", body: [
            "custom_name": trimmed,
            "name": trimmed,
            "emirate": selectedEmirate,
            "service_radius_km": Int(serviceRadiusKm),
            "zone_ids": Array(selectedIds)
        ])
        toast = "Added \(trimmed) (\(selectedEmirate))"
        await loadZones()
    }
}

// MARK: - 5. Schedule Hub (Recurring Weekly Off-Days + Seat Capacity 1–4 + Copy/Edit Day + API-Verified Shift Clock)

struct StaffScheduleHubView: View {
    init() {}

    @State private var selectedSection = "Slots"
    @State private var selectedDay = "Monday"
    @State private var daySlots: [String: [String]] = [:]
    @State private var weeklyOffDays: Set<String> = []
    @State private var seatCapacity: Int = 1
    @State private var customStart = "10:00"
    @State private var customEnd = "19:00"
    @State private var holidays: [[String: Any]] = []
    @State private var holidayDate = Date()
    @State private var holidayReason = "Personal Time Off"
    @State private var shiftStatus: [String: Any] = [:]
    @State private var isLoading = true
    @State private var statusBanner: String?
    @State private var statusBannerIsError = false
    @State private var catalogSlotIdsByDayAndTime: [String: Int] = [:]
    @State private var catalogFallbackSlotIdsByTime: [String: Int] = [:]

    private let days = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
    private let standardHalfHourSlots = [
        "09:00", "09:30", "10:00", "10:30", "11:00", "11:30",
        "12:00", "12:30", "13:00", "13:30", "14:00", "14:30",
        "15:00", "15:30", "16:00", "16:30", "17:00", "17:30",
        "18:00", "18:30", "19:00", "19:30", "20:00", "20:30", "21:00"
    ]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(["Slots", "14-Day Rota", "Time Off", "Shift", "Drivers"], id: \.self) { sec in
                        Button {
                            selectedSection = sec
                        } label: {
                            Text(sec)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(selectedSection == sec ? .black : StaffTheme.ink)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 9)
                                .background(selectedSection == sec ? StaffTheme.gold : StaffTheme.surface)
                                .clipShape(Capsule())
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }

            if let banner = statusBanner {
                Text(banner)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(10)
                    .frame(maxWidth: .infinity)
                    .background(statusBannerIsError ? Color.red.opacity(0.88) : StaffTheme.emerald.opacity(0.9))
            }

            if selectedSection == "Slots" {
                slotsManagerView
            } else if selectedSection == "14-Day Rota" {
                StaffRotaTimelineView(embedded: true)
            } else if selectedSection == "Time Off" {
                holidaysManagerView
            } else if selectedSection == "Shift" {
                shiftClockView
            } else {
                StaffDriversManageContentView()
            }
        }
        .background(StaffTheme.background.ignoresSafeArea())
        .navigationTitle("Schedule & Shifts")
        .task {
            await loadScheduleEverything()
        }
    }

    private var slotsManagerView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Seat Capacity 1–4 Stepper
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Concurrent Seat / Stylist Capacity")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Text("Accept up to \(seatCapacity) simultaneous bookings per slot")
                            .font(.caption2)
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                    Spacer()
                    Stepper("\(seatCapacity) \(seatCapacity == 1 ? "Seat" : "Seats")", value: $seatCapacity, in: 1...4)
                        .font(.caption.weight(.heavy))
                        .foregroundStyle(StaffTheme.gold)
                        .fixedSize()
                }
                .padding(12)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 12))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(days, id: \.self) { d in
                            let isOff = weeklyOffDays.contains(d)
                            let count = isOff ? 0 : (daySlots[d]?.count ?? 0)
                            Button {
                                selectedDay = d
                            } label: {
                                VStack(spacing: 2) {
                                    Text(String(d.prefix(3)))
                                        .font(.caption.weight(.bold))
                                    Text(isOff ? "OFF" : "\(count)")
                                        .font(.system(size: 10, weight: .heavy))
                                }
                                .foregroundStyle(selectedDay == d ? .white : (isOff ? .red : StaffTheme.textMuted))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(selectedDay == d ? StaffTheme.rose : StaffTheme.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                        }
                    }
                }

                // Recurring Weekly Off-Day Toggle for Selected Day
                Toggle(isOn: Binding(
                    get: { weeklyOffDays.contains(selectedDay) },
                    set: { isOff in
                        let previousOffDays = weeklyOffDays
                        if isOff { weeklyOffDays.insert(selectedDay) }
                        else { weeklyOffDays.remove(selectedDay) }
                        let daySnapshot = selectedDay
                        let payloadOffDays = Array(weeklyOffDays)
                        Task {
                            do {
                                let res = try await StaffAPIClient.shared.post("staff/working-hours", body: [
                                    "recurring_off_days": payloadOffDays
                                ])
                                if res["ok"] != nil && !res.bool("ok", fallback: true) {
                                    throw StaffApiError(message: res.string("message", fallback: "Could not save weekly off-day."), code: 422)
                                }
                                if let serverOffs = res["recurring_off_days"] as? [String] {
                                    weeklyOffDays = Set(serverOffs.map { $0.capitalized })
                                }
                                statusBannerIsError = false
                                statusBanner = isOff
                                    ? "Marked every \(daySnapshot) as weekly off-day."
                                    : "Marked \(daySnapshot) as a working day."
                            } catch {
                                weeklyOffDays = previousOffDays
                                statusBannerIsError = true
                                statusBanner = (error as? StaffApiError)?.message ?? "Could not update weekly off-day right now."
                            }
                        }
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Mark Every \(selectedDay) as Recurring Weekly Off-Day")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Text("Automatically blocks \(selectedDay)s from instant booking")
                            .font(.caption2)
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                }
                .tint(StaffTheme.rose)
                .padding(12)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 12))

                if !weeklyOffDays.contains(selectedDay) {
                    HStack(spacing: 8) {
                        Button {
                            Task {
                                let targetDay = selectedDay
                                do {
                                    let res = try await StaffAPIClient.shared.post("staff/time-slots/generate", body: [
                                        "days": [targetDay],
                                        "start_time": "09:00",
                                        "end_time": "21:00",
                                        "duration_minutes": 30,
                                        "seat": seatCapacity
                                    ])
                                    if res["ok"] != nil && !res.bool("ok", fallback: true) {
                                        throw StaffApiError(message: res.string("message", fallback: "Could not generate 30-min slots."), code: 422)
                                    }
                                    statusBannerIsError = false
                                    statusBanner = res.string("message", fallback: "Generated 30-min slots for \(targetDay)")
                                    await loadScheduleEverything()
                                } catch {
                                    statusBannerIsError = true
                                    statusBanner = (error as? StaffApiError)?.message ?? "Could not generate 30-min slots right now."
                                }
                            }
                        } label: {
                            Label("Auto 30m", systemImage: "wand.and.stars")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background(StaffTheme.gold)
                                .clipShape(Capsule())
                        }

                        Button {
                            Task {
                                let sourceDay = selectedDay
                                let targetDays = days.filter { $0 != sourceDay && !weeklyOffDays.contains($0) }
                                guard !targetDays.isEmpty else {
                                    statusBannerIsError = true
                                    statusBanner = "No other working days to copy to."
                                    return
                                }
                                do {
                                    let res = try await StaffAPIClient.shared.post("staff/time-slots/copy", body: [
                                        "from": sourceDay,
                                        "to": targetDays
                                    ])
                                    if res["ok"] != nil && !res.bool("ok", fallback: true) {
                                        throw StaffApiError(message: res.string("message", fallback: "Could not copy slots to working days."), code: 422)
                                    }
                                    statusBannerIsError = false
                                    statusBanner = res.string("message", fallback: "Copied \(sourceDay)'s slots to all working days!")
                                    await loadScheduleEverything()
                                } catch {
                                    statusBannerIsError = true
                                    statusBanner = (error as? StaffApiError)?.message ?? "Could not copy slots right now."
                                }
                            }
                        } label: {
                            Label("Copy to Working Days", systemImage: "doc.on.doc")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(StaffTheme.ink)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .background(StaffTheme.surfaceElevated)
                                .clipShape(Capsule())
                        }
                    }

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                        let activeSet = Set(daySlots[selectedDay] ?? [])
                        ForEach(standardHalfHourSlots, id: \.self) { slot in
                            let isSelected = activeSet.contains(slot)
                            Button {
                                var arr = daySlots[selectedDay] ?? []
                                if let idx = arr.firstIndex(of: slot) {
                                    arr.remove(at: idx)
                                } else {
                                    arr.append(slot)
                                    arr.sort()
                                }
                                daySlots[selectedDay] = arr
                            } label: {
                                Text(slot)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(isSelected ? .white : StaffTheme.textMuted)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(isSelected ? StaffTheme.emerald : StaffTheme.surface)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        TextField("Start (10:00)", text: $customStart)
                            .font(.caption)
                            .padding(10)
                            .background(StaffTheme.surface)
                            .foregroundStyle(StaffTheme.ink)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        TextField("End (19:00)", text: $customEnd)
                            .font(.caption)
                            .padding(10)
                            .background(StaffTheme.surface)
                            .foregroundStyle(StaffTheme.ink)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        Button {
                            Task {
                                let startClean = customStart.trimmingCharacters(in: .whitespacesAndNewlines)
                                let endClean = customEnd.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !startClean.isEmpty, !endClean.isEmpty else {
                                    statusBannerIsError = true
                                    statusBanner = "Please enter both start and end times."
                                    return
                                }
                                do {
                                    let res = try await StaffAPIClient.shared.post("staff/time-slots/custom", body: [
                                        "type": selectedDay,
                                        "time_start": startClean,
                                        "time_end": endClean,
                                        "seat": seatCapacity
                                    ])
                                    if res["ok"] != nil && !res.bool("ok", fallback: true) {
                                        throw StaffApiError(message: res.string("message", fallback: "Could not save custom window."), code: 422)
                                    }
                                    statusBannerIsError = false
                                    statusBanner = "Saved custom window \(startClean)–\(endClean) for \(selectedDay)"
                                    await loadScheduleEverything()
                                } catch {
                                    statusBannerIsError = true
                                    statusBanner = (error as? StaffApiError)?.message ?? "Could not save custom window right now."
                                }
                            }
                        } label: {
                            Text("Add Window")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(StaffTheme.ink)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(StaffTheme.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }

                Button {
                    Task {
                        do {
                            var shiftsPayload: [[String: Any]] = []
                            for dayName in days {
                                let isOff = weeklyOffDays.contains(dayName)
                                let slotsForDay = (daySlots[dayName] ?? []).sorted()
                                if isOff {
                                    shiftsPayload.append([
                                        "day": dayName,
                                        "is_off": true,
                                        "is_working": false
                                    ])
                                } else if let start = slotsForDay.first, let end = slotsForDay.last {
                                    shiftsPayload.append([
                                        "day": dayName,
                                        "is_off": false,
                                        "is_working": true,
                                        "start_time": start,
                                        "end_time": end
                                    ])
                                }
                            }
                            let res = try await StaffAPIClient.shared.post("staff/working-hours", body: [
                                "recurring_off_days": Array(weeklyOffDays),
                                "shifts": shiftsPayload
                            ])
                            if res["ok"] != nil && !res.bool("ok", fallback: true) {
                                throw StaffApiError(message: res.string("message", fallback: "Could not save schedule."), code: 422)
                            }
                            if !catalogSlotIdsByDayAndTime.isEmpty || !catalogFallbackSlotIdsByTime.isEmpty {
                                var selectedIds: [Int] = []
                                for dayName in days where !weeklyOffDays.contains(dayName) {
                                    for time in (daySlots[dayName] ?? []) {
                                        if let sid = catalogSlotIdsByDayAndTime["\(dayName)|\(time)"] ?? catalogFallbackSlotIdsByTime[time] {
                                            selectedIds.append(sid)
                                        }
                                    }
                                }
                                let uniqueIds = Array(Set(selectedIds)).sorted()
                                if !uniqueIds.isEmpty {
                                    let tsRes = try await StaffAPIClient.shared.post("staff/time-slots", body: [
                                        "time_slot_ids": uniqueIds
                                    ])
                                    if tsRes["ok"] != nil && !tsRes.bool("ok", fallback: true) {
                                        throw StaffApiError(message: tsRes.string("message", fallback: "Could not sync time slots."), code: 422)
                                    }
                                }
                            }
                            statusBannerIsError = false
                            statusBanner = "Saved weekly schedule (\(seatCapacity) seat capacity)!"
                        } catch {
                            statusBannerIsError = true
                            statusBanner = (error as? StaffApiError)?.message ?? "Could not save schedule right now."
                        }
                    }
                } label: {
                    Text("Save Weekly Schedule & Capacity")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(StaffTheme.rose)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
            }
            .padding(16)
        }
    }

    private var holidaysManagerView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("ADD SHORT HOLIDAY / BLOCK TIME OFF")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(StaffTheme.gold)
                    DatePicker("Date", selection: $holidayDate, displayedComponents: [.date])
                    TextField("Reason (e.g. Bridal Academy / Leave)", text: $holidayReason)
                        .padding(10)
                        .background(StaffTheme.surfaceElevated)
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                    Button {
                        Task {
                            let df = DateFormatter()
                            df.dateFormat = "yyyy-MM-dd"
                            let dateStr = df.string(from: holidayDate)
                            do {
                                _ = try await StaffAPIClient.shared.post("addShortHoliday", body: [
                                    "date": dateStr,
                                    "reason": holidayReason
                                ])
                                statusBannerIsError = false
                                statusBanner = "Blocked \(dateStr) on your calendar."
                                await loadScheduleEverything()
                            } catch {
                                statusBannerIsError = true
                                statusBanner = (error as? StaffApiError)?.message ?? "Could not block \(dateStr) right now."
                            }
                        }
                    } label: {
                        Text("Block Date")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(StaffTheme.rose)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(16)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 16))

                ForEach(Array(holidays.enumerated()), id: \.offset) { _, h in
                    let hid = h.int("id")
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(h.string("date", fallback: h.string("start_date", fallback: "Holiday")))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(StaffTheme.ink)
                            Text(h.string("reason", fallback: "Blocked Time Off"))
                                .font(.caption)
                                .foregroundStyle(StaffTheme.textMuted)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            Task {
                                do {
                                    _ = try await StaffAPIClient.shared.post("deleteHoliday", body: ["id": hid, "holiday_id": hid])
                                    holidays.removeAll { $0.int("id") == hid }
                                    statusBannerIsError = false
                                    statusBanner = "Removed blocked date."
                                } catch {
                                    statusBannerIsError = true
                                    statusBanner = (error as? StaffApiError)?.message ?? "Could not remove blocked date right now."
                                }
                            }
                        } label: {
                            Image(systemName: "trash.fill")
                                .foregroundStyle(.red)
                        }
                    }
                    .padding(14)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(16)
        }
    }

    private var shiftClockView: some View {
        let clockedIn = shiftStatus.bool("clocked_in", fallback: shiftStatus.bool("is_clocked_in"))
        return VStack(spacing: 18) {
            Spacer()
            Image(systemName: clockedIn ? "clock.badge.checkmark.fill" : "clock.fill")
                .font(.system(size: 56))
                .foregroundStyle(clockedIn ? StaffTheme.emerald : StaffTheme.gold)

            Text(clockedIn ? "On Active Duty Shift" : "Currently Off Shift")
                .font(.title3.weight(.heavy))
                .foregroundStyle(StaffTheme.ink)

            Text(clockedIn
                 ? "Live GPS duty heartbeats are active while clocked in."
                 : "Clock in at the start of your shift to enable instant dispatch & attendance tracking.")
                .font(.caption)
                .foregroundStyle(StaffTheme.textMuted)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)

            Button {
                Task {
                    if clockedIn {
                        if let _ = try? await StaffAPIClient.shared.post("staff/shift/clock-out") {
                            shiftStatus["clocked_in"] = false
                            StaffLocationTracker.shared.setDutyStatus(isOnlineOrOnShift: false)
                            statusBannerIsError = false
                            statusBanner = "Clocked out cleanly."
                        } else {
                            statusBannerIsError = true
                            statusBanner = "Clock-out failed — please check your internet connection."
                        }
                    } else {
                        if let _ = try? await StaffAPIClient.shared.post("staff/shift/clock-in") {
                            shiftStatus["clocked_in"] = true
                            StaffLocationTracker.shared.requestPermissionsIfNeeded()
                            StaffLocationTracker.shared.setDutyStatus(isOnlineOrOnShift: true)
                            statusBannerIsError = false
                            statusBanner = "Clocked in! Live shift active."
                        } else {
                            statusBannerIsError = true
                            statusBanner = "Clock-in failed — please verify connection and retry."
                        }
                    }
                }
            } label: {
                Text(clockedIn ? "Clock Out of Shift" : "Clock In Now")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(clockedIn ? Color.red : StaffTheme.emerald)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            .padding(.horizontal, 28)
            Spacer()
        }
    }

    private func slotsInRange(start: String, end: String) -> [String] {
        let s = String(start.prefix(5))
        let e = String(end.prefix(5))
        guard !s.isEmpty, !e.isEmpty else { return [] }
        return standardHalfHourSlots.filter { $0 >= s && $0 <= e }
    }

    private func applyServerSchedulePayload(_ res: [String: Any], mergeExistingDaySlots: Bool) {
        let sched = res.dict("schedule") ?? res.dict("data") ?? res
        let cap = sched.int("seat_capacity", fallback: res.int("seat_capacity", fallback: seatCapacity))
        if cap >= 1 {
            seatCapacity = min(4, max(1, cap))
        }

        var loadedOffs: Set<String> = mergeExistingDaySlots ? weeklyOffDays : []
        if let offs = (res["recurring_off_days"] as? [String])
            ?? (sched["recurring_off_days"] as? [String])
            ?? (sched["off_days"] as? [String])
            ?? (res["off_days"] as? [String]) {
            if !mergeExistingDaySlots {
                loadedOffs = Set(offs.map { $0.capitalized })
            } else {
                loadedOffs.formUnion(offs.map { $0.capitalized })
            }
        }

        var slotById: [Int: [String: Any]] = [:]
        var dayTimeMap: [String: Int] = [:]
        var fallbackMap: [String: Int] = [:]
        for slot in res.dictArray("time_slots") {
            let sid = slot.int("id")
            let slotType = slot.string("type").trimmingCharacters(in: .whitespacesAndNewlines).capitalized
            let shortTime = String(slot.string("time_start").prefix(5))
            if sid > 0 {
                slotById[sid] = slot
                if !shortTime.isEmpty {
                    if days.contains(slotType) {
                        dayTimeMap["\(slotType)|\(shortTime)"] = sid
                    } else {
                        fallbackMap[shortTime] = sid
                    }
                }
            }
        }
        if !dayTimeMap.isEmpty { catalogSlotIdsByDayAndTime = dayTimeMap }
        if !fallbackMap.isEmpty { catalogFallbackSlotIdsByTime = fallbackMap }

        let rawSelectedIds = (res["selected_ids"] as? [Any]) ?? (sched["selected_ids"] as? [Any]) ?? []
        let selectedIds: [Int] = rawSelectedIds.compactMap {
            if let i = $0 as? Int { return i }
            if let n = $0 as? NSNumber { return n.intValue }
            return Int("\($0)")
        }
        var selectedByDay: [String: Set<String>] = [:]
        var generalSelectedTimes: Set<String> = []
        for sid in selectedIds {
            guard let slot = slotById[sid] else { continue }
            let slotType = slot.string("type").trimmingCharacters(in: .whitespacesAndNewlines).capitalized
            let shortTime = String(slot.string("time_start").prefix(5))
            guard !shortTime.isEmpty else { continue }
            if days.contains(slotType) {
                selectedByDay[slotType, default: []].insert(shortTime)
            } else {
                generalSelectedTimes.insert(shortTime)
            }
        }

        var hydrated: [String: [String]] = mergeExistingDaySlots ? daySlots : [:]
        for (dName, times) in selectedByDay {
            hydrated[dName] = times.sorted()
        }

        let weeklyShifts = res.dictArray("weekly_shifts").isEmpty ? sched.dictArray("weekly_shifts") : res.dictArray("weekly_shifts")
        for shift in weeklyShifts {
            let dName = shift.string("day").capitalized
            guard days.contains(dName) else { continue }
            if shift.bool("is_off") {
                loadedOffs.insert(dName)
                continue
            }
            if shift.bool("is_working") {
                let sTime = shift.string("start_time")
                let eTime = shift.string("end_time")
                let rangeSlots = slotsInRange(start: sTime, end: eTime)
                if hydrated[dName] == nil || hydrated[dName]!.isEmpty {
                    if !rangeSlots.isEmpty {
                        hydrated[dName] = rangeSlots
                    } else if !generalSelectedTimes.isEmpty {
                        hydrated[dName] = generalSelectedTimes.sorted()
                    }
                }
            }
        }

        if weeklyShifts.isEmpty && !generalSelectedTimes.isEmpty {
            let sortedGeneral = generalSelectedTimes.sorted()
            for d in days where !loadedOffs.contains(d) && hydrated[d] == nil {
                hydrated[d] = sortedGeneral
            }
        }

        for d in days {
            if let arr = sched[d.lowercased()] as? [String], !arr.isEmpty {
                hydrated[d] = arr
            } else if let arr = sched[d] as? [String], !arr.isEmpty {
                hydrated[d] = arr
            }
        }

        weeklyOffDays = loadedOffs
        daySlots = hydrated
    }

    private func loadScheduleEverything() async {
        isLoading = true
        defer { isLoading = false }

        if let res = try? await StaffAPIClient.shared.get("staff/time-slots") {
            applyServerSchedulePayload(res, mergeExistingDaySlots: false)
        }

        if let wRes = try? await StaffAPIClient.shared.get("staff/working-hours") {
            applyServerSchedulePayload(wRes, mergeExistingDaySlots: true)
        }

        if let hRes = try? await StaffAPIClient.shared.get("getHolidays") {
            holidays = hRes.dictArray("holidays").isEmpty ? hRes.dictArray("data") : hRes.dictArray("holidays")
        }

        if let sRes = try? await StaffAPIClient.shared.get("staff/shift/status") {
            shiftStatus = sRes.dict("data") ?? sRes
        }
    }
}

// MARK: - 5B. 4-Tab Chauffeur Fleet, Day×Driver×Slot×Area×Price Matrix, Agency Roster & Team Directory

struct StaffDriversManageView: View {
    init() {}

    var body: some View {
        StaffDriversManageContentView()
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationTitle("Drivers & Agency Team")
    }
}

private struct StaffDriversManageContentView: View {
    @State private var subTab = "Fleet Assign"
    @State private var drivers: [[String: Any]] = []
    @State private var matrixRows: [[String: Any]] = []
    @State private var agencyRoster: [[String: Any]] = []
    @State private var invitePhoneOrEmail = ""

    // Matrix builder state
    @State private var matrixDay = "Monday"
    @State private var matrixDriverId: Int = 0
    @State private var matrixSlot = "10:00 - 14:00"
    @State private var matrixArea = "Dubai Marina"
    @State private var matrixPriceAED = "35"

    // Agency roster state
    @State private var newStaffName = ""
    @State private var newStaffRole = "Senior Beautician"

    @State private var isLoading = true
    @State private var activeDriverChat: StaffChatConversationItem?
    @State private var toast: String?
    @State private var toastIsError = false
    @State private var availableTimeSlots: [[String: Any]] = []
    @State private var selectedMatrixSlotId: Int = 0

    private let subTabs = ["Fleet Assign", "Pricing Matrix", "Agency Roster", "Team Directory"]
    private let weekdays = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

    var body: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(subTabs, id: \.self) { tab in
                        Button {
                            subTab = tab
                        } label: {
                            Text(tab)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(subTab == tab ? .black : StaffTheme.ink)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(subTab == tab ? StaffTheme.gold : StaffTheme.surface)
                                .clipShape(Capsule())
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }

            if let toast {
                Text(toast)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(10)
                    .frame(maxWidth: .infinity)
                    .background(toastIsError ? Color.red.opacity(0.88) : StaffTheme.emerald.opacity(0.9))
            }

            if subTab == "Team Directory" {
                StaffAgencyTeamView(embedded: true)
            } else if subTab == "Pricing Matrix" {
                driverPricingMatrixView
            } else if subTab == "Agency Roster" {
                agencyRosterView
            } else {
                fleetAssignView
            }
        }
        .navigationDestination(item: $activeDriverChat) { conv in
            StaffChatThreadView(conversation: conv)
        }
        .task {
            await loadAllFleetData()
        }
    }

    private var fleetAssignView: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                TextField("Invite driver by UAE phone or email...", text: $invitePhoneOrEmail)
                    .font(.caption)
                    .padding(10)
                    .background(StaffTheme.surface)
                    .foregroundStyle(StaffTheme.ink)
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                Button {
                    Task {
                        let target = invitePhoneOrEmail.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !target.isEmpty else { return }
                        invitePhoneOrEmail = ""
                        let inviteBody: [String: Any] = [
                            "phone": target,
                            "email": target,
                            "identifier": target
                        ]
                        if (try? await StaffAPIClient.shared.post("staff/drivers", body: inviteBody)) == nil {
                            _ = try? await StaffAPIClient.shared.post("staff/driver-slots", body: inviteBody)
                        }
                        toast = "Driver invitation sent to \(target)!"
                        await loadAllFleetData()
                    }
                } label: {
                    Text("Invite")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(StaffTheme.gold)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            }
            .padding(.horizontal, 16)

            if isLoading {
                Spacer()
                ProgressView().tint(StaffTheme.rose)
                Spacer()
            } else if drivers.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "car.2.fill")
                        .font(.system(size: 38))
                        .foregroundStyle(StaffTheme.textMuted)
                    Text("No Assigned Drivers Yet")
                        .font(.headline)
                        .foregroundStyle(StaffTheme.ink)
                    Text("Invite your dedicated Lipslay Chauffeur above for home-service transit coordination.")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 36)
                }
                Spacer()
            } else {
                List {
                    ForEach(Array(drivers.enumerated()), id: \.offset) { _, drv in
                        let uid = drv.int("user_id", fallback: drv.int("id"))
                        let name = drv.string("name", fallback: "Lipslay Driver")
                        let phone = drv.string("phone", fallback: drv.string("mobile"))
                        let vehicle = drv.string("vehicle", fallback: drv.string("plate_number", fallback: "Chauffeur Fleet"))

                        HStack(spacing: 12) {
                            StaffAvatarView(url: drv.string("avatar"), name: name, size: 44)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(name)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(StaffTheme.ink)
                                Text(phone.isEmpty ? vehicle : "\(vehicle) • \(phone)")
                                    .font(.caption2)
                                    .foregroundStyle(StaffTheme.textMuted)
                            }
                            Spacer()
                            if uid > 0 {
                                Button {
                                    Task {
                                        await StaffVoipCallManager.shared.startOutgoingCall(
                                            calleeId: uid,
                                            peerName: name,
                                            peerAvatar: drv.string("avatar"),
                                            isVideo: false
                                        )
                                    }
                                } label: {
                                    Image(systemName: "phone.fill")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 32, height: 32)
                                        .background(StaffTheme.emerald)
                                        .clipShape(Circle())
                                }
                                .buttonStyle(.plain)
                            }
                            Button {
                                Task {
                                    activeDriverChat = await StaffChatResolution.openDirectChat(
                                        targetUserId: uid,
                                        fallbackTitle: name,
                                        fallbackPhone: phone,
                                        role: "driver"
                                    )
                                }
                            } label: {
                                Text("Chat")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(StaffTheme.rose)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .listRowBackground(StaffTheme.surface)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
    }

    private var driverPricingMatrixView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("DAY × DRIVER × SLOT × AREA × PRICE MATRIX")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(StaffTheme.gold)

                    HStack {
                        Picker("Day", selection: $matrixDay) {
                            ForEach(weekdays, id: \.self) { d in Text(d).tag(d) }
                        }
                        .tint(StaffTheme.gold)

                        if !drivers.isEmpty {
                            Picker("Driver", selection: $matrixDriverId) {
                                Text("Any Chauffeur").tag(0)
                                ForEach(Array(drivers.enumerated()), id: \.offset) { _, d in
                                    let did = d.int("id", fallback: d.int("user_id"))
                                    Text(d.string("name", fallback: "Driver #\(did)")).tag(did)
                                }
                            }
                            .tint(StaffTheme.ink)
                        }
                    }

                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            matrixSlotField
                            matrixAreaField
                            matrixPriceField
                                .frame(width: 64)
                        }
                        VStack(spacing: 8) {
                            matrixSlotField
                            HStack(spacing: 8) {
                                matrixAreaField
                                matrixPriceField
                                    .frame(width: 84)
                            }
                        }
                    }

                    Button {
                        Task {
                            await addMatrixRule()
                        }
                    } label: {
                        Text("+ Save Dispatch Matrix Rule")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(StaffTheme.gold)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
                .padding(14)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 14))

                ForEach(Array(matrixRows.enumerated()), id: \.offset) { idx, r in
                    let slotText = resolveMatrixSlotLabel(for: r)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(r.string("day", fallback: "Daily")) • \(slotText)")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(StaffTheme.ink)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Text("Area: \(r.string("area", fallback: "Dubai"))")
                                .font(.caption2)
                                .foregroundStyle(StaffTheme.textMuted)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text("AED \(r.string("price", fallback: "35"))")
                            .font(.subheadline.weight(.black))
                            .foregroundStyle(StaffTheme.gold)
                        Button(role: .destructive) {
                            Task { await deleteMatrixRow(at: idx) }
                        } label: {
                            Image(systemName: "trash").font(.caption).foregroundStyle(.red)
                        }
                    }
                    .padding(12)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(16)
        }
        .refreshable {
            await loadAllFleetData()
        }
    }

    private var matrixSlotField: some View {
        Group {
            if !availableTimeSlots.isEmpty {
                Picker("Slot", selection: $selectedMatrixSlotId) {
                    ForEach(Array(availableTimeSlots.enumerated()), id: \.offset) { _, ts in
                        let sid = ts.int("id")
                        let lbl = ts.string("label", fallback: "\(ts.string("time_start")) - \(ts.string("time_end"))")
                        Text(lbl).tag(sid)
                    }
                }
                .tint(StaffTheme.ink)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(StaffTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                TextField("Slot (e.g. 10:00 - 14:00)", text: $matrixSlot)
                    .font(.caption)
                    .padding(9)
                    .background(StaffTheme.surfaceElevated)
                    .foregroundStyle(StaffTheme.ink)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var matrixAreaField: some View {
        TextField("UAE Area (e.g. Marina)", text: $matrixArea)
            .font(.caption)
            .padding(9)
            .background(StaffTheme.surfaceElevated)
            .foregroundStyle(StaffTheme.ink)
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var matrixPriceField: some View {
        TextField("AED", text: $matrixPriceAED)
            .keyboardType(.decimalPad)
            .font(.caption.weight(.bold))
            .padding(9)
            .background(StaffTheme.surfaceElevated)
            .foregroundStyle(StaffTheme.gold)
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func resolveMatrixSlotLabel(for row: [String: Any]) -> String {
        let explicit = row.string("slot")
        if !explicit.isEmpty { return explicit }
        let sid = row.int("time_slot_id")
        if sid > 0, let match = availableTimeSlots.first(where: { $0.int("id") == sid }) {
            let lbl = match.string("label")
            if !lbl.isEmpty { return lbl }
            let start = String(match.string("time_start").prefix(5))
            let end = String(match.string("time_end").prefix(5))
            if !start.isEmpty && !end.isEmpty { return "\(start) - \(end)" }
        }
        return "All Day"
    }

    private func addMatrixRule() async {
        let resolvedDriverId = matrixDriverId > 0
            ? matrixDriverId
            : (drivers.first?.int("id", fallback: drivers.first?.int("user_id") ?? 0) ?? 0)
        let resolvedSlotId = selectedMatrixSlotId > 0
            ? selectedMatrixSlotId
            : (availableTimeSlots.first?.int("id") ?? 0)

        guard resolvedDriverId > 0 else {
            toastIsError = true
            toast = "Please invite/select a driver before saving a matrix rule."
            return
        }
        guard resolvedSlotId > 0 else {
            toastIsError = true
            toast = "No time slots loaded yet — please pull to refresh."
            return
        }

        let priceVal = Double(matrixPriceAED.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 35
        let newRow: [String: Any] = [
            "day": matrixDay,
            "driver_id": resolvedDriverId,
            "time_slot_id": resolvedSlotId,
            "area": matrixArea.trimmingCharacters(in: .whitespacesAndNewlines),
            "price": priceVal,
            "capacity": 1,
            "status": "active"
        ]
        let updated = [newRow] + matrixRows
        do {
            let res = try await StaffAPIClient.shared.post("staff/expert-driver-slots", body: [
                "slots": updated
            ])
            if res["ok"] != nil && !res.bool("ok", fallback: true) {
                throw StaffApiError(message: res.string("message", fallback: "Could not save matrix rule."), code: 422)
            }
            toastIsError = false
            toast = res.string("message", fallback: "Saved \(matrixDay) • \(matrixArea) • AED \(Int(priceVal)) rule!")
            await loadAllFleetData()
        } catch {
            toastIsError = true
            toast = (error as? StaffApiError)?.message ?? "Could not save matrix rule."
        }
    }

    private func deleteMatrixRow(at idx: Int) async {
        guard matrixRows.indices.contains(idx) else { return }
        let previous = matrixRows
        matrixRows.remove(at: idx)
        do {
            let res = try await StaffAPIClient.shared.post("staff/expert-driver-slots", body: [
                "slots": matrixRows
            ])
            if res["ok"] != nil && !res.bool("ok", fallback: true) {
                throw StaffApiError(message: res.string("message", fallback: "Could not delete matrix rule."), code: 422)
            }
            toastIsError = false
            toast = "Removed matrix rule."
        } catch {
            matrixRows = previous
            toastIsError = true
            toast = (error as? StaffApiError)?.message ?? "Could not remove matrix rule."
        }
    }

    private var rosterNameField: some View {
        TextField("Specialist Full Name", text: $newStaffName)
            .font(.caption)
            .padding(9)
            .background(StaffTheme.surfaceElevated)
            .foregroundStyle(StaffTheme.ink)
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var rosterRoleField: some View {
        TextField("Role (e.g. Nail Tech)", text: $newStaffRole)
            .font(.caption)
            .padding(9)
            .background(StaffTheme.surfaceElevated)
            .foregroundStyle(StaffTheme.ink)
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var rosterAddButton: some View {
        Button {
            let clean = newStaffName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return }
            let cleanRole = newStaffRole.trimmingCharacters(in: .whitespacesAndNewlines)
            let entry: [String: Any] = [
                "name": clean,
                "role": cleanRole.isEmpty ? "Salon Specialist" : cleanRole,
                "active": true
            ]
            let updatedRoster = agencyRoster + [entry]
            Task {
                do {
                    _ = try await StaffAPIClient.shared.post("staff/profile", body: [
                        "agency_roster": updatedRoster
                    ])
                    newStaffName = ""
                    agencyRoster = updatedRoster
                    toastIsError = false
                    toast = "Added \(clean) to salon roster!"
                } catch {
                    toastIsError = true
                    toast = (error as? StaffApiError)?.message ?? "Could not save \(clean) to roster. Please check connection."
                }
            }
        } label: {
            Text("Add")
                .font(.caption.weight(.bold))
                .lineLimit(1)
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(StaffTheme.rose)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private var agencyRosterView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("AGENCY / SALON STAFF ROSTER")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(StaffTheme.gold)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            rosterNameField
                            rosterRoleField
                            rosterAddButton
                        }
                        VStack(spacing: 8) {
                            rosterNameField
                            HStack(spacing: 8) {
                                rosterRoleField
                                rosterAddButton
                            }
                        }
                    }
                }
                .padding(14)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 14))

                if agencyRoster.isEmpty {
                    Text("Add your in-house stylists, nail artists & therapists above to assign multi-seat bookings.")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                        .padding(16)
                } else {
                    ForEach(Array(agencyRoster.enumerated()), id: \.offset) { _, member in
                        HStack(spacing: 12) {
                            StaffAvatarView(url: member.string("avatar"), name: member.string("name", fallback: "Pro"), size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(member.string("name", fallback: "Salon Specialist"))
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(StaffTheme.ink)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                Text(member.string("role", fallback: "Specialist"))
                                    .font(.caption2)
                                    .foregroundStyle(StaffTheme.gold)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            Spacer()
                            Text("ACTIVE")
                                .font(.system(size: 9, weight: .heavy))
                                .foregroundStyle(StaffTheme.emerald)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(StaffTheme.emerald.opacity(0.15))
                                .clipShape(Capsule())
                        }
                        .padding(12)
                        .background(StaffTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
            .padding(16)
        }
    }

    private func loadAllFleetData() async {
        isLoading = true
        defer { isLoading = false }
        var loadedRoster: [[String: Any]] = []
        if let res = try? await StaffAPIClient.shared.get("staff/drivers") {
            let drvList = res.dictArray("drivers").isEmpty ? res.dictArray("data") : res.dictArray("drivers")
            drivers = drvList
            if matrixDriverId == 0, let first = drvList.first {
                matrixDriverId = first.int("id", fallback: first.int("user_id"))
            }
            for d in drvList {
                var item = d
                if item.string("role").isEmpty {
                    item["role"] = "Chauffeur / Driver"
                }
                loadedRoster.append(item)
            }
        }
        if let mRes = try? await StaffAPIClient.shared.get("staff/expert-driver-slots") {
            let slotsList = mRes.dictArray("slots")
            matrixRows = slotsList.isEmpty ? (mRes.dictArray("matrix").isEmpty ? mRes.dictArray("data") : mRes.dictArray("matrix")) : slotsList
            let ts = mRes.dictArray("time_slots")
            if !ts.isEmpty {
                availableTimeSlots = ts
                if selectedMatrixSlotId == 0, let firstTs = ts.first {
                    selectedMatrixSlotId = firstTs.int("id")
                }
            }
        }
        if availableTimeSlots.isEmpty, let dRes = try? await StaffAPIClient.shared.get("staff/driver-slots") {
            if matrixRows.isEmpty {
                let fallbackRows = dRes.dictArray("matrix").isEmpty ? dRes.dictArray("data") : dRes.dictArray("matrix")
                if !fallbackRows.isEmpty { matrixRows = fallbackRows }
            }
            let ts = dRes.dictArray("time_slots")
            if !ts.isEmpty {
                availableTimeSlots = ts
                if selectedMatrixSlotId == 0, let firstTs = ts.first {
                    selectedMatrixSlotId = firstTs.int("id")
                }
            }
        }
        if availableTimeSlots.isEmpty, let tRes = try? await StaffAPIClient.shared.get("staff/time-slots") {
            let ts = tRes.dictArray("time_slots")
            if !ts.isEmpty {
                availableTimeSlots = ts
                if selectedMatrixSlotId == 0, let firstTs = ts.first {
                    selectedMatrixSlotId = firstTs.int("id")
                }
            }
        }
        if let aRes = try? await StaffAPIClient.shared.get("agencies") {
            let root = aRes.dict("data") ?? aRes
            let agenciesList = root.dictArray("agencies").isEmpty
                ? (root.dictArray("staff").isEmpty ? root.dictArray("data") : root.dictArray("staff"))
                : root.dictArray("agencies")
            for a in agenciesList {
                var item = a
                if item.string("role").isEmpty {
                    item["role"] = a.string("designation", fallback: "Agency Partner")
                }
                loadedRoster.append(item)
            }
        }
        if let pRes = try? await StaffAPIClient.shared.get("staff/profile") {
            let p = pRes.dict("data") ?? pRes.dict("staff") ?? pRes
            let savedRoster = p.dictArray("agency_roster")
            if !savedRoster.isEmpty {
                loadedRoster = savedRoster + loadedRoster
            }
        }
        agencyRoster = loadedRoster
    }
}

// MARK: - 6. Portfolio Studio (Public/Private, Pin-Cover, Avatar, 720p MP4 Video + Thumbnail, 24h Story, Policies & Zero-Bypass Banner)

struct StaffPortfolioGridView: View {
    init() {}

    @State private var filter = "All"
    @State private var galleryItems: [[String: Any]] = []
    @State private var reelItems: [[String: Any]] = []
    @State private var isLoading = true
    @State private var isUploading = false
    @State private var uploadVisibilityPublic = true
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showCameraStudio = false
    @State private var showStoryComposer = false
    @State private var showPoliciesSheet = false
    @State private var cancellationPolicy = "Free rescheduling up to 4 hours prior to appointment."
    @State private var hygienePolicy = "100% sterilized salon tools, sealed disposable kits & Municipality-approved products."
    @State private var toast: String?

    private var combinedItems: [[String: Any]] {
        var merged: [[String: Any]] = []
        for g in galleryItems {
            var copy = g
            let url = g.string("url", fallback: g.string("image", fallback: g.string("video_url")))
            let isVid = g.string("media_type").lowercased() == "video"
                || g.string("type").lowercased() == "video"
                || g.bool("is_video")
                || url.lowercased().hasSuffix(".mp4")
                || url.lowercased().hasSuffix(".mov")
            copy["_kind"] = isVid ? "Videos" : "Photos"
            copy["_display_url"] = StaffMediaURL.resolve(g.string("thumbnail_url", fallback: url))
            merged.append(copy)
        }
        for r in reelItems {
            var copy = r
            copy["_kind"] = "Reels"
            copy["_display_url"] = StaffMediaURL.resolve(r.string("thumbnail_url", fallback: r.string("cover_url", fallback: r.string("poster"))))
            merged.append(copy)
        }
        if filter == "All" { return merged }
        return merged.filter { $0.string("_kind") == filter }
    }

    var body: some View {
        VStack(spacing: 10) {
            // Anti-Circumvention Zero-Bypass Banner
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.shield.fill")
                    .foregroundStyle(StaffTheme.gold)
                Text("Zero-Bypass Policy: Never embed personal mobile numbers, WhatsApp links, or external QR codes in portfolio media.")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(hex: 0x2B192E))

            // Upload & 24h Story Bar
            HStack(spacing: 8) {
                Button {
                    showCameraStudio = true
                } label: {
                    Label("0.5x–3x Studio", systemImage: "camera.aperture")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(StaffTheme.rose)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                PhotosPicker(selection: $selectedPhotoItem, matching: .any(of: [.images, .videos])) {
                    Label(isUploading ? "Uploading..." : "Upload 720p", systemImage: "photo.badge.plus")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(StaffTheme.gold)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .onChange(of: selectedPhotoItem) { _, newItem in
                    guard let newItem else { return }
                    Task {
                        await handlePickedPortfolioItem(newItem)
                        selectedPhotoItem = nil
                    }
                }

                Button {
                    showStoryComposer = true
                } label: {
                    Label("24h Story", systemImage: "sparkles.tv")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 10)
                        .background(StaffTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(.horizontal, 16)

            // Upload Visibility Toggle + Storefront Policies Button
            HStack {
                Toggle(isOn: $uploadVisibilityPublic) {
                    Text(uploadVisibilityPublic ? "Visibility: Public Storefront" : "Visibility: Private Vault")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(uploadVisibilityPublic ? StaffTheme.emerald : StaffTheme.textMuted)
                }
                .tint(StaffTheme.emerald)

                Button {
                    showPoliciesSheet = true
                } label: {
                    Label("Policies", systemImage: "doc.text.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(StaffTheme.gold)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(StaffTheme.surface)
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 16)

            HStack(spacing: 8) {
                ForEach(["All", "Photos", "Videos", "Reels"], id: \.self) { tab in
                    Button {
                        filter = tab
                    } label: {
                        Text(tab)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(filter == tab ? .black : StaffTheme.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(filter == tab ? StaffTheme.gold : StaffTheme.surface)
                            .clipShape(Capsule())
                    }
                }
            }
            .padding(.horizontal, 16)

            if let toast {
                Text(toast)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(StaffTheme.emerald)
            }

            if isLoading {
                Spacer()
                ProgressView().tint(StaffTheme.rose)
                Spacer()
            } else if combinedItems.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 40))
                        .foregroundStyle(StaffTheme.textMuted)
                    Text("Your Portfolio Grid is Empty")
                        .font(.headline)
                        .foregroundStyle(StaffTheme.ink)
                    Text("Upload before/after transformations, salon photos, or 720p MP4 videos above.")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 36)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                        ForEach(Array(combinedItems.enumerated()), id: \.offset) { _, item in
                            let mid = item.int("id")
                            let kind = item.string("_kind")
                            let dispUrl = item.string("_display_url")
                            let isPublicFlag = item.bool("is_public", fallback: item.string("visibility", fallback: "public").lowercased() != "private")
                            let isHidden = !isPublicFlag
                            let isCover = item.bool("is_cover") || item.bool("pinned_cover")

                            ZStack(alignment: .topTrailing) {
                                AsyncImage(url: URL(string: dispUrl)) { phase in
                                    if case .success(let img) = phase {
                                        img.resizable().scaledToFill()
                                    } else {
                                        ZStack {
                                            StaffTheme.surfaceElevated
                                            Image(systemName: kind == "Photos" ? "photo" : "play.rectangle.fill")
                                                .foregroundStyle(StaffTheme.gold)
                                        }
                                    }
                                }
                                .frame(height: 128)
                                .clipped()
                                .opacity(isHidden ? 0.45 : 1.0)

                                HStack(spacing: 4) {
                                    if isCover {
                                        Image(systemName: "pin.fill")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(.black)
                                            .padding(4)
                                            .background(StaffTheme.gold)
                                            .clipShape(Circle())
                                    }
                                    if isHidden {
                                        Image(systemName: "eye.slash.fill")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(.white)
                                            .padding(4)
                                            .background(Color.black.opacity(0.75))
                                            .clipShape(Circle())
                                    }
                                    if kind != "Photos" {
                                        Image(systemName: "play.fill")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(.white)
                                            .padding(4)
                                            .background(Color.black.opacity(0.6))
                                            .clipShape(Circle())
                                    }
                                }
                                .padding(6)
                            }
                            .contextMenu {
                                if kind == "Photos" && mid > 0 {
                                    Button {
                                        Task {
                                            _ = try? await StaffAPIClient.shared.post("staff/gallery/\(mid)/as-avatar")
                                            toast = "Updated specialist profile avatar!"
                                        }
                                    } label: {
                                        Label("Set as Profile Avatar", systemImage: "person.crop.circle.badge.checkmark")
                                    }

                                    Button {
                                        Task {
                                            _ = try? await StaffAPIClient.shared.post("staff/gallery/\(mid)/pin-cover")
                                            toast = "Pinned as 16:9 Storefront Cover!"
                                            await loadPortfolio()
                                        }
                                    } label: {
                                        Label("Pin as Storefront Cover", systemImage: "pin.fill")
                                    }
                                }
                                if mid > 0 {
                                    Button {
                                        Task {
                                            let mediaTypeStr = kind == "Reels" ? "reel" : (kind == "Videos" ? "video" : "photo")
                                            let makePublic = isHidden
                                            do {
                                                let res = try await StaffAPIClient.shared.post("staff/media/visibility", body: [
                                                    "id": mid,
                                                    "media_type": mediaTypeStr,
                                                    "is_public": makePublic,
                                                    "visibility": makePublic ? "public" : "private"
                                                ])
                                                if res["ok"] != nil && !res.bool("ok", fallback: true) {
                                                    throw StaffApiError(message: res.string("message", fallback: "Could not update media visibility."), code: 422)
                                                }
                                                toast = makePublic ? "Media is now public on storefront." : "Media hidden from storefront."
                                                await loadPortfolio()
                                            } catch {
                                                toast = (error as? StaffApiError)?.message ?? "Could not update media visibility."
                                            }
                                        }
                                    } label: {
                                        Label(isHidden ? "Make Public on Storefront" : "Make Private (Hide)", systemImage: isHidden ? "eye" : "eye.slash")
                                    }

                                    Button(role: .destructive) {
                                        Task {
                                            if kind == "Reels" {
                                                _ = try? await StaffAPIClient.shared.delete("discover/reels/\(mid)")
                                            } else {
                                                if (try? await StaffAPIClient.shared.post("staff/gallery/\(mid)/delete", body: ["id": mid])) == nil {
                                                    _ = try? await StaffAPIClient.shared.delete("staff/gallery/\(mid)")
                                                }
                                            }
                                            await loadPortfolio()
                                        }
                                    } label: {
                                        Label("Delete Media", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 4)
                }
            }
        }
        .background(StaffTheme.background.ignoresSafeArea())
        .navigationTitle("Portfolio Studio")
        .fullScreenCover(isPresented: $showCameraStudio) {
            StaffCameraStudioSheet(title: "Portfolio Camera Studio", mode: .photoAndVideo, allowViewOnceToggle: false) { captured in
                Task {
                    await uploadPortfolioMedia(
                        data: captured.data,
                        isVideo: captured.isVideo,
                        fileName: captured.fileName,
                        mimeType: captured.mimeType,
                        thumbnailData: captured.thumbnailData
                    )
                }
            }
        }
        .sheet(isPresented: $showStoryComposer) {
            StaffPostStatusSheet {
                toast = "Posted 24h Status Story!"
            }
        }
        .sheet(isPresented: $showPoliciesSheet) {
            NavigationStack {
                Form {
                    Section("Cancellation & Rescheduling Policy") {
                        TextField("Cancellation policy...", text: $cancellationPolicy, axis: .vertical)
                            .lineLimit(3...5)
                    }
                    Section("Salon Hygiene & Safety Standards") {
                        TextField("Hygiene standards...", text: $hygienePolicy, axis: .vertical)
                            .lineLimit(3...5)
                    }
                    Section {
                        Button("Save Storefront Policies") {
                            Task {
                                _ = try? await StaffAPIClient.shared.post("staff/profile", body: [
                                    "cancellation_policy": cancellationPolicy,
                                    "hygiene_policy": hygienePolicy
                                ])
                                showPoliciesSheet = false
                                toast = "Storefront policies updated!"
                            }
                        }
                    }
                }
                .navigationTitle("Storefront Policies")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Close") { showPoliciesSheet = false }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .task {
            await loadPortfolio()
        }
    }

    private func handlePickedPortfolioItem(_ item: PhotosPickerItem) async {
        let isVid = item.supportedContentTypes.contains { $0.conforms(to: .movie) || $0.conforms(to: .video) }
        if isVid, let rawData = try? await item.loadTransferable(type: Data.self) {
            let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("portfolio_raw_\(Int(Date().timeIntervalSince1970)).mov")
            try? rawData.write(to: tmp, options: .atomic)
            defer { try? FileManager.default.removeItem(at: tmp) }
            if let transcoded = try? await StaffVideoTranscoder.transcodeTo720pMP4(sourceURL: tmp) {
                await uploadPortfolioMedia(
                    data: transcoded.data,
                    isVideo: true,
                    fileName: transcoded.mp4URL.lastPathComponent,
                    mimeType: "video/mp4",
                    thumbnailData: transcoded.thumbnailData
                )
            }
        } else if let data = try? await item.loadTransferable(type: Data.self) {
            await uploadPortfolioMedia(
                data: data,
                isVideo: false,
                fileName: "portfolio_\(Int(Date().timeIntervalSince1970)).jpg",
                mimeType: "image/jpeg",
                thumbnailData: nil
            )
        }
    }

    private func loadPortfolio() async {
        isLoading = true
        defer { isLoading = false }

        if let galRes = try? await StaffAPIClient.shared.get("staff/gallery") {
            let photos = galRes.dictArray("gallery").isEmpty ? galRes.dictArray("data") : galRes.dictArray("gallery")
            let videos = galRes.dictArray("videos")
            galleryItems = photos + videos
        }
        if let prof = try? await StaffAPIClient.shared.get("getStaffProfile") {
            let root = prof.dict("data") ?? prof.dict("staff") ?? prof
            if galleryItems.isEmpty {
                galleryItems = root.dictArray("gallery").isEmpty ? root.dictArray("portfolio") : root.dictArray("gallery")
            }
            let cp = root.string("cancellation_policy")
            if !cp.isEmpty { cancellationPolicy = cp }
            let hp = root.string("hygiene_policy")
            if !hp.isEmpty { hygienePolicy = hp }
        }
        if let rRes = try? await StaffAPIClient.shared.get("staff/reels", query: ["scope": "own"]) {
            reelItems = rRes.dictArray("reels").isEmpty ? rRes.dictArray("data") : rRes.dictArray("reels")
        }
    }

    private func uploadPortfolioMedia(data: Data, isVideo: Bool, fileName: String, mimeType: String, thumbnailData: Data?) async {
        isUploading = true
        defer { isUploading = false }
        let endpoint = isVideo ? "staff/gallery/video" : "staff/gallery/upload"
        let mediaTypeStr = isVideo ? "video" : "photo"
        var fields: [String: String] = [
            "media_type": mediaTypeStr,
            "is_public": uploadVisibilityPublic ? "1" : "0",
            "visibility": uploadVisibilityPublic ? "public" : "private"
        ]
        if let thumb = thumbnailData {
            fields["thumbnail_base64"] = thumb.base64EncodedString()
        }
        do {
            let res = try await StaffAPIClient.shared.uploadMultipart(
                endpoint,
                fields: fields,
                fileField: isVideo ? "video" : "image",
                fileName: fileName,
                mimeType: mimeType,
                fileData: data
            )
            if !uploadVisibilityPublic {
                let uploadedId = res.dict("item")?.int("id")
                    ?? res.dict("video")?.int("id")
                    ?? res.int("id")
                if uploadedId > 0 {
                    _ = try? await StaffAPIClient.shared.post("staff/media/visibility", body: [
                        "id": uploadedId,
                        "media_type": mediaTypeStr,
                        "is_public": false,
                        "visibility": "private"
                    ])
                }
            }
            toast = isVideo ? "720p MP4 portfolio video uploaded!" : "Portfolio photo uploaded!"
            await loadPortfolio()
        } catch {
            toast = (error as? StaffApiError)?.message ?? "Upload failed — please check connection and retry."
        }
    }
}

// MARK: - 7. Real Multipart KYC & DED Trade License Uploader (`/getStaffProfile` fallback + PDF `.fileImporter` + Real Failure Banner)

struct StaffKYCDocsView: View {
    init() {}

    private let docSlots: [(kind: String, title: String, subtitle: String, icon: String)] = [
        ("emirates_id", "UAE Emirates ID (Front & Back)", "Mandatory identity verification for UAE specialists (Image or PDF)", "creditcard.and.123"),
        ("kyc_document", "Passport & UAE Residency Visa", "Passport bio page & valid residency authorization (Image or PDF)", "doc.badge.person.crop"),
        ("license", "Agency / Salon DED Trade License", "DED Salon Trade License or MOHRE Freelance Permit (Image or PDF)", "checkmark.seal.text.page.fill"),
        ("owner_id", "Agency / Salon Owner Emirates ID", "Establishment Partner / Authorized Signatory ID for Salon & Spa accounts", "building.columns.fill")
    ]

    @State private var uploadedStatuses: [String: String] = [:]
    @State private var activeKindForCamera: String?
    @State private var selectedPhotoKind: String = "emirates_id"
    @State private var pickerItem: PhotosPickerItem?
    @State private var pdfImportKind: String?
    @State private var showPdfImporter = false
    @State private var uploadingKind: String?
    @State private var statusBanner: String?
    @State private var errorBanner: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let banner = statusBanner {
                    Text(banner)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(StaffTheme.emerald.opacity(0.9))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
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
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.9))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                ForEach(docSlots, id: \.kind) { slot in
                    let st = uploadedStatuses[slot.kind] ?? "Pending Upload"
                    let isUploadingThis = uploadingKind == slot.kind

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            Image(systemName: slot.icon)
                                .font(.title3)
                                .foregroundStyle(StaffTheme.gold)
                                .frame(width: 40, height: 40)
                                .background(StaffTheme.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 10))

                            VStack(alignment: .leading, spacing: 2) {
                                Text(slot.title)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(StaffTheme.ink)
                                Text(slot.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(StaffTheme.textMuted)
                            }
                            Spacer()
                            Text(st)
                                .font(.system(size: 10, weight: .heavy))
                                .foregroundStyle(st.lowercased().contains("verif") || st.lowercased().contains("upload") ? StaffTheme.emerald : StaffTheme.gold)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(StaffTheme.surfaceElevated)
                                .clipShape(Capsule())
                        }

                        HStack(spacing: 8) {
                            Button {
                                activeKindForCamera = slot.kind
                            } label: {
                                Label("Camera", systemImage: "camera.viewfinder")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background(StaffTheme.rose)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }

                            PhotosPicker(selection: Binding(
                                get: { selectedPhotoKind == slot.kind ? pickerItem : nil },
                                set: { newVal in
                                    selectedPhotoKind = slot.kind
                                    pickerItem = newVal
                                }
                            ), matching: .images) {
                                Label(isUploadingThis ? "Uploading..." : "Photo", systemImage: "photo")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.black)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background(StaffTheme.gold)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }

                            Button {
                                pdfImportKind = slot.kind
                                showPdfImporter = true
                            } label: {
                                Label("PDF / File", systemImage: "doc.fill")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(StaffTheme.ink)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background(StaffTheme.surfaceElevated)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }
                    .padding(16)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))
                }
            }
            .padding(16)
        }
        .background(StaffTheme.background.ignoresSafeArea())
        .navigationTitle("KYC & Agency Docs")
        .onChange(of: pickerItem) { _, newItem in
            guard let newItem else { return }
            let kind = selectedPhotoKind
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    await uploadKycFile(kind: kind, data: data, fileName: "\(kind)_\(Int(Date().timeIntervalSince1970)).jpg", mimeType: "image/jpeg")
                }
                pickerItem = nil
            }
        }
        .fileImporter(
            isPresented: $showPdfImporter,
            allowedContentTypes: [.pdf, .image],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let fileURL = urls.first, let kind = pdfImportKind {
                Task {
                    let accessed = fileURL.startAccessingSecurityScopedResource()
                    defer { if accessed { fileURL.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: fileURL), !data.isEmpty {
                        let isPdf = fileURL.pathExtension.lowercased() == "pdf"
                        let name = fileURL.lastPathComponent.isEmpty
                            ? "\(kind)_\(Int(Date().timeIntervalSince1970)).\(isPdf ? "pdf" : "jpg")"
                            : fileURL.lastPathComponent
                        await uploadKycFile(
                            kind: kind,
                            data: data,
                            fileName: name,
                            mimeType: isPdf ? "application/pdf" : "image/jpeg"
                        )
                    } else {
                        errorBanner = "Unable to read the selected document file."
                    }
                }
            }
        }
        .fullScreenCover(isPresented: Binding(
            get: { activeKindForCamera != nil },
            set: { if !$0 { activeKindForCamera = nil } }
        )) {
            if let kind = activeKindForCamera {
                StaffCameraStudioSheet(title: "Scan KYC Document", mode: .photoOnly, allowViewOnceToggle: false) { captured in
                    activeKindForCamera = nil
                    Task {
                        await uploadKycFile(kind: kind, data: captured.data, fileName: captured.fileName, mimeType: "image/jpeg")
                    }
                }
            }
        }
        .task {
            await loadKycProfileStatus()
        }
    }

    private func loadKycProfileStatus() async {
        var profileDict: [String: Any] = [:]
        if let res = try? await StaffAPIClient.shared.get("staff/profile") {
            profileDict = res.dict("data") ?? res.dict("staff") ?? res
        }
        if profileDict.isEmpty, let res = try? await StaffAPIClient.shared.get("getStaffProfile") {
            profileDict = res.dict("data") ?? res.dict("staff") ?? res
        }
        if !profileDict.string("emirates_id").isEmpty { uploadedStatuses["emirates_id"] = "Uploaded ✓" }
        if !profileDict.string("kyc_document").isEmpty { uploadedStatuses["kyc_document"] = "Uploaded ✓" }
        if !profileDict.string("license").isEmpty || !profileDict.string("trade_license").isEmpty {
            uploadedStatuses["license"] = "Uploaded ✓"
        }
        if !profileDict.string("owner_id").isEmpty { uploadedStatuses["owner_id"] = "Uploaded ✓" }
    }

    private func uploadKycFile(kind: String, data: Data, fileName: String, mimeType: String) async {
        uploadingKind = kind
        errorBanner = nil
        statusBanner = nil
        defer { uploadingKind = nil }

        if let res = try? await StaffAPIClient.shared.uploadMultipart(
            "staff/kyc-upload",
            fields: ["kind": kind, "document_type": kind],
            fileField: "file",
            fileName: fileName,
            mimeType: mimeType,
            fileData: data
        ), res["error"] == nil {
            uploadedStatuses[kind] = "Uploaded ✓"
            statusBanner = "Uploaded \(kind.replacingOccurrences(of: "_", with: " ").capitalized) for compliance verification!"
        } else {
            errorBanner = "Failed to upload \(kind.replacingOccurrences(of: "_", with: " ")). Please check your internet connection and file size, then try again."
        }
    }
}

// MARK: - 8. Boost & Grow Suite Wrapper (`StaffBoostGrowView` -> `StaffGrowHubView`)

struct StaffBoostGrowView: View {
    init() {}

    var body: some View {
        StaffGrowHubView()
    }
}

// MARK: - 9. Product Shop Full CRUD (Camera + Library Upload, Sale Price, Stock, Publish/Draft Toggle, Edit & Delete)

struct StaffProductsShopView: View {
    init() {}

    @State private var products: [[String: Any]] = []
    @State private var isLoading = true
    @State private var showEditorSheet = false
    @State private var editingProduct: [String: Any]?
    @State private var deleteErrorMessage: String?

    var body: some View {
        Group {
            if isLoading {
                ProgressView().tint(StaffTheme.rose)
            } else if products.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "bag.badge.plus")
                        .font(.system(size: 44))
                        .foregroundStyle(StaffTheme.gold)
                    Text("Sell Beauty & Aftercare Products")
                        .font(.headline)
                        .foregroundStyle(StaffTheme.ink)
                    Text("Add salon shampoos, serums, nail kits, lashes, or retail bundles directly to your storefront.")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 36)
                    Button {
                        editingProduct = nil
                        showEditorSheet = true
                    } label: {
                        Text("+ Add First Product")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                            .background(StaffTheme.rose)
                            .clipShape(Capsule())
                    }
                }
            } else {
                List {
                    ForEach(Array(products.enumerated()), id: \.offset) { _, p in
                        let pid = p.int("id")
                        let title = p.string("name", fallback: p.string("title", fallback: "Product"))
                        let price = p.string("price", fallback: "0")
                        let salePrice = p.string("sale_price", fallback: p.string("discount_price"))
                        let stock = p.int("stock", fallback: p.int("quantity", fallback: 10))
                        let isPublished = p.bool("is_published", fallback: p.bool("active", fallback: true))

                        HStack(spacing: 12) {
                            StaffAvatarView(url: p.string("image"), name: title, size: 48)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(title)
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(StaffTheme.ink)
                                    Text(isPublished ? "LIVE" : "DRAFT")
                                        .font(.system(size: 8.5, weight: .black))
                                        .foregroundStyle(isPublished ? .black : StaffTheme.ink)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(isPublished ? StaffTheme.emerald : StaffTheme.surfaceElevated)
                                        .clipShape(Capsule())
                                }
                                if !salePrice.isEmpty && salePrice != "0" {
                                    HStack(spacing: 5) {
                                        Text("AED \(salePrice)")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(StaffTheme.gold)
                                        Text("AED \(price)")
                                            .font(.caption2)
                                            .strikethrough()
                                            .foregroundStyle(StaffTheme.textMuted)
                                        Text("• Stock: \(stock)")
                                            .font(.caption2)
                                            .foregroundStyle(StaffTheme.textMuted)
                                    }
                                } else {
                                    Text("AED \(price) • In Stock: \(stock)")
                                        .font(.caption)
                                        .foregroundStyle(StaffTheme.gold)
                                }
                            }
                            Spacer()
                            Button {
                                editingProduct = p
                                showEditorSheet = true
                            } label: {
                                Image(systemName: "pencil")
                                    .foregroundStyle(StaffTheme.gold)
                                    .padding(6)
                            }
                            .buttonStyle(.plain)

                            Button(role: .destructive) {
                                Task {
                                    await deleteProduct(id: pid)
                                }
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.red)
                                    .padding(6)
                            }
                            .buttonStyle(.plain)
                        }
                        .listRowBackground(StaffTheme.surface)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StaffTheme.background.ignoresSafeArea())
        .navigationTitle("Product Shop")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editingProduct = nil
                    showEditorSheet = true
                } label: {
                    Label("Add", systemImage: "plus.circle.fill")
                        .foregroundStyle(StaffTheme.gold)
                }
            }
        }
        .sheet(isPresented: $showEditorSheet) {
            StaffProductEditorSheet(existing: editingProduct) {
                Task { await loadProducts() }
            }
        }
        .task {
            await loadProducts()
        }
        .alert("Could Not Delete Product", isPresented: Binding(
            get: { deleteErrorMessage != nil },
            set: { if !$0 { deleteErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { deleteErrorMessage = nil }
        } message: {
            Text(deleteErrorMessage ?? "Please check your connection and try again.")
        }
    }

    private func deleteProduct(id pid: Int) async {
        guard pid > 0 else { return }
        deleteErrorMessage = nil
        var deleted = false
        var lastError: Error?
        do {
            _ = try await StaffAPIClient.shared.post("staff/products/\(pid)/delete")
            deleted = true
        } catch {
            lastError = error
            do {
                _ = try await StaffAPIClient.shared.delete("staff/products/\(pid)")
                deleted = true
            } catch {
                lastError = error
            }
        }
        if deleted {
            products.removeAll { $0.int("id") == pid }
        } else {
            deleteErrorMessage = (lastError as? StaffApiError)?.message ?? "Could not delete product. Please try again."
        }
    }

    private func loadProducts() async {
        isLoading = true
        defer { isLoading = false }
        if let res = try? await StaffAPIClient.shared.get("staff/products") {
            products = res.dictArray("products").isEmpty ? res.dictArray("data") : res.dictArray("products")
        }
    }
}

private struct StaffProductEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    let existing: [String: Any]?
    let onSaved: () -> Void

    @State private var name = ""
    @State private var price = ""
    @State private var salePrice = ""
    @State private var stock = "10"
    @State private var isPublished = true
    @State private var descriptionText = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var showCameraStudio = false
    @State private var imageData: Data?
    @State private var safetyError: String?
    @State private var saveErrorMessage: String?
    @State private var showSaveErrorAlert = false
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Form {
                if let err = safetyError {
                    Section {
                        Text(err).foregroundStyle(.red).font(.caption.weight(.bold))
                    }
                }

                Section("Product Details") {
                    TextField("Product Name (e.g. Keratin Repair Mask)", text: $name)
                    TextField("Regular Price (AED)", text: $price)
                        .keyboardType(.decimalPad)
                    TextField("Discount / Sale Price (AED, optional)", text: $salePrice)
                        .keyboardType(.decimalPad)
                    TextField("Available Stock Count", text: $stock)
                        .keyboardType(.numberPad)
                    Toggle("Published on Storefront", isOn: $isPublished)
                    TextField("Product Description & Ingredients", text: $descriptionText, axis: .vertical)
                        .lineLimit(2...4)
                }

                Section("Product Photography") {
                    Button {
                        showCameraStudio = true
                    } label: {
                        Label("Capture Product Photo with Camera", systemImage: "camera.fill")
                    }

                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label(imageData == nil ? "Choose Photo from Library" : "Product Photo Attached ✓", systemImage: "photo")
                    }
                    .onChange(of: photoItem) { _, item in
                        guard let item else { return }
                        Task {
                            imageData = try? await item.loadTransferable(type: Data.self)
                        }
                    }
                }

                Section {
                    Button {
                        Task { await saveProduct() }
                    } label: {
                        Text(isSaving ? "Saving..." : (existing == nil ? "Create Product" : "Update Product"))
                            .fontWeight(.bold)
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || price.isEmpty || isSaving)
                }
            }
            .navigationTitle(existing == nil ? "Add Product" : "Edit Product")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
            .fullScreenCover(isPresented: $showCameraStudio) {
                StaffCameraStudioSheet(title: "Product Photo Studio", mode: .photoOnly, allowViewOnceToggle: false) { captured in
                    imageData = captured.data
                }
            }
            .onAppear {
                if let ex = existing {
                    name = ex.string("name", fallback: ex.string("title"))
                    price = ex.string("price")
                    salePrice = ex.string("sale_price", fallback: ex.string("discount_price"))
                    stock = "\(ex.int("stock", fallback: 10))"
                    isPublished = ex.bool("is_published", fallback: ex.bool("active", fallback: true))
                    descriptionText = ex.string("description")
                }
            }
            .alert("Unable to Save Product", isPresented: $showSaveErrorAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(saveErrorMessage ?? "Please check your details and try again.")
            }
        }
    }

    private func saveProduct() async {
        if let violation = StaffContentSafetyFilter.validatePublicText(name + " " + descriptionText) {
            safetyError = violation
            return
        }
        safetyError = nil
        saveErrorMessage = nil
        isSaving = true
        defer { isSaving = false }

        let pid = existing?.int("id") ?? 0
        let endpoint = pid > 0 ? "staff/products/\(pid)" : "staff/products"
        do {
            if let img = imageData {
                var fields: [String: String] = [
                    "name": name,
                    "title": name,
                    "price": price,
                    "sale_price": salePrice,
                    "stock": stock,
                    "is_published": isPublished ? "1" : "0",
                    "active": isPublished ? "1" : "0",
                    "description": descriptionText
                ]
                if pid > 0 {
                    fields["_method"] = "PATCH"
                }
                _ = try await StaffAPIClient.shared.uploadMultipart(
                    endpoint,
                    fields: fields,
                    fileField: "image",
                    fileName: "prod_\(Int(Date().timeIntervalSince1970)).jpg",
                    mimeType: "image/jpeg",
                    fileData: img
                )
            } else {
                let body: [String: Any] = [
                    "name": name,
                    "title": name,
                    "price": Double(price) ?? 0,
                    "sale_price": Double(salePrice) ?? 0,
                    "stock": Int(stock) ?? 10,
                    "is_published": isPublished ? 1 : 0,
                    "active": isPublished ? 1 : 0,
                    "description": descriptionText
                ]
                if pid > 0 {
                    do {
                        _ = try await StaffAPIClient.shared.patch(endpoint, body: body)
                    } catch let err as StaffApiError where err.code == 405 {
                        _ = try await StaffAPIClient.shared.put(endpoint, body: body)
                    }
                } else {
                    _ = try await StaffAPIClient.shared.post(endpoint, body: body)
                }
            }
            onSaved()
            dismiss()
        } catch {
            let msg = (error as? StaffApiError)?.message ?? error.localizedDescription
            saveErrorMessage = msg
            safetyError = msg
            showSaveErrorAlert = true
        }
    }
}

// MARK: - 10. Direct Walk-In / CRM Quick Booking Sheet (`StaffAddBookingSheet`)

struct StaffAddBookingSheet: View {
    @Environment(\.dismiss) private var dismiss
    var prefillCustomerName: String = ""
    var prefillNotes: String = ""
    var onCreated: (([String: Any]) -> Void)? = nil

    @State private var customerName = ""
    @State private var customerPhone = "+971"
    @State private var services: [[String: Any]] = []
    @State private var selectedServiceId: Int = 0
    @State private var customPrice = ""
    @State private var appointmentDate = Date().addingTimeInterval(3600)
    @State private var isHomeService = false
    @State private var addressText = ""
    @State private var notes = ""
    @State private var isSubmitting = false
    @State private var errorText: String?

    // Optional `1..6` Reference Photos before or right after creating Walk-In booking
    @State private var selectedRefPickerItems: [PhotosPickerItem] = []
    @State private var stagedReferenceJpegs: [Data] = []
    @State private var showWalkInRefCamera = false
    @State private var createdBookingResponse: [String: Any]?
    @State private var createdOrderId: Int = 0
    @State private var uploadedPostCreateCount: Int = 0
    @State private var isUploadingRefPhotos = false

    var body: some View {
        NavigationStack {
            Form {
                if let err = errorText {
                    Section {
                        Text(err).foregroundStyle(.red).font(.caption)
                    }
                }

                if createdOrderId > 0 {
                    Section("Booking #\(createdOrderId) Created!") {
                        Label("Walk-In Order #\(createdOrderId) is confirmed.", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(StaffTheme.emerald)
                            .font(.subheadline.weight(.bold))

                        if uploadedPostCreateCount > 0 {
                            Text("Uploaded \(uploadedPostCreateCount)/6 client reference photo\(uploadedPostCreateCount == 1 ? "" : "s") to Order #\(createdOrderId).")
                                .font(.caption)
                                .foregroundStyle(StaffTheme.gold)
                        } else {
                            Text("Optionally attach up to 6 client & style reference photos right now, or tap Done.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        if uploadedPostCreateCount < 6 {
                            let slotsLeft = max(1, 6 - uploadedPostCreateCount)
                            HStack(spacing: 10) {
                                Button {
                                    showWalkInRefCamera = true
                                } label: {
                                    Label("Camera", systemImage: "camera.fill")
                                        .font(.caption.weight(.bold))
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(StaffTheme.rose)
                                .disabled(isUploadingRefPhotos)

                                PhotosPicker(
                                    selection: $selectedRefPickerItems,
                                    maxSelectionCount: slotsLeft,
                                    matching: .images
                                ) {
                                    Label(isUploadingRefPhotos ? "Uploading..." : "Add Ref Photos (\(slotsLeft) left)", systemImage: "photo.on.rectangle.angled")
                                        .font(.caption.weight(.bold))
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(StaffTheme.gold)
                                .disabled(isUploadingRefPhotos)
                            }
                        }

                        Button {
                            if let res = createdBookingResponse {
                                onCreated?(res)
                            }
                            dismiss()
                        } label: {
                            HStack {
                                Spacer()
                                Text(uploadedPostCreateCount > 0 ? "Done" : "Skip Reference Photos & Finish")
                                    .fontWeight(.bold)
                                Spacer()
                            }
                        }
                        .disabled(isUploadingRefPhotos)
                    }
                } else {
                    Section("Client Information") {
                        TextField("Client Full Name", text: $customerName)
                        TextField("UAE Mobile (+97150...)", text: $customerPhone)
                            .keyboardType(.phonePad)
                    }

                    Section("Beauty Service & Date") {
                        if !services.isEmpty {
                            Picker("Service", selection: $selectedServiceId) {
                                ForEach(Array(services.enumerated()), id: \.offset) { _, s in
                                    let sid = s.int("id", fallback: s.int("service_id"))
                                    Text("\(s.string("name", fallback: s.string("title"))) — AED \(s.string("price", fallback: "0"))")
                                        .tag(sid)
                                }
                            }
                        }
                        TextField("Custom / Agreed Price (AED, optional)", text: $customPrice)
                            .keyboardType(.decimalPad)
                        DatePicker("Appointment Time", selection: $appointmentDate)
                    }

                    Section("Location & Notes") {
                        Toggle("Home / Hotel Visit", isOn: $isHomeService)
                        if isHomeService {
                            TextField("Villa / Tower, Street & UAE Area", text: $addressText)
                        }
                        TextField("Specialist / Allergy Notes (optional)", text: $notes, axis: .vertical)
                            .lineLimit(2...4)
                    }

                    Section("📷 Client & Style Reference Photos (Optional, up to 6)") {
                        if !stagedReferenceJpegs.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 10) {
                                    ForEach(Array(stagedReferenceJpegs.enumerated()), id: \.offset) { idx, imgData in
                                        ZStack(alignment: .topTrailing) {
                                            if let uiImg = UIImage(data: imgData) {
                                                Image(uiImage: uiImg)
                                                    .resizable()
                                                    .scaledToFill()
                                                    .frame(width: 72, height: 72)
                                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                            }
                                            Button {
                                                if stagedReferenceJpegs.indices.contains(idx) { stagedReferenceJpegs.remove(at: idx) }
                                            } label: {
                                                Image(systemName: "xmark.circle.fill")
                                                    .foregroundStyle(.white, .black.opacity(0.75))
                                                    .padding(3)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        }

                        if stagedReferenceJpegs.count < 6 {
                            HStack(spacing: 12) {
                                Button {
                                    showWalkInRefCamera = true
                                } label: {
                                    Label("Camera", systemImage: "camera.fill")
                                        .font(.caption.weight(.bold))
                                }
                                .buttonStyle(.bordered)

                                PhotosPicker(
                                    selection: $selectedRefPickerItems,
                                    maxSelectionCount: max(1, 6 - stagedReferenceJpegs.count),
                                    matching: .images
                                ) {
                                    Label("Select Photos (\(stagedReferenceJpegs.count)/6)", systemImage: "photo.on.rectangle.angled")
                                        .font(.caption.weight(.bold))
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }

                    Section {
                        Button {
                            Task { await createWalkInBooking() }
                        } label: {
                            HStack {
                                Spacer()
                                Text(isSubmitting ? "Creating Booking..." : "Confirm Booking")
                                    .fontWeight(.bold)
                                Spacer()
                            }
                        }
                        .disabled(customerName.trimmingCharacters(in: .whitespaces).isEmpty || isSubmitting)
                    }
                }
            }
            .navigationTitle("New Client Booking")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(createdOrderId > 0 ? "Done" : "Cancel") {
                        if let res = createdBookingResponse {
                            onCreated?(res)
                        }
                        dismiss()
                    }
                }
            }
            .onChange(of: selectedRefPickerItems) { _, items in
                guard !items.isEmpty else { return }
                let pickedSnapshot = items
                selectedRefPickerItems = []
                Task {
                    await handlePickedReferenceItems(pickedSnapshot)
                }
            }
            .fullScreenCover(isPresented: $showWalkInRefCamera) {
                StaffCameraStudioSheet(
                    title: "Walk-In Reference Photo",
                    mode: .photoOnly,
                    allowViewOnceToggle: false
                ) { captured in
                    let jpeg = StaffOrderReferenceMedia.normalizedJpegData(from: captured.data)
                    if createdOrderId > 0 {
                        Task { await uploadPostCreatedRefPhotos([jpeg], orderId: createdOrderId) }
                    } else if stagedReferenceJpegs.count < 6 {
                        stagedReferenceJpegs.append(jpeg)
                    }
                }
            }
            .onAppear {
                if customerName.isEmpty && !prefillCustomerName.isEmpty {
                    customerName = prefillCustomerName
                }
                if notes.isEmpty && !prefillNotes.isEmpty {
                    notes = prefillNotes
                }
            }
            .task {
                var loaded: [[String: Any]] = []
                if let res = try? await StaffAPIClient.shared.get("staff/bookings/form") {
                    let root = res.dict("data") ?? res
                    loaded = root.dictArray("services")
                }
                if loaded.isEmpty, let res = try? await StaffAPIClient.shared.get("staff/services") {
                    loaded = res.dictArray("services").isEmpty ? res.dictArray("data") : res.dictArray("services")
                }
                services = loaded.filter { StaffBeautyCatalog.isBeautyService($0) }
                if let first = services.first {
                    selectedServiceId = first.int("id", fallback: first.int("service_id"))
                }
            }
        }
    }

    private func handlePickedReferenceItems(_ items: [PhotosPickerItem]) async {
        var newJpegs: [Data] = []
        let limit = createdOrderId > 0 ? max(0, 6 - uploadedPostCreateCount) : max(0, 6 - stagedReferenceJpegs.count)
        guard limit > 0 else { return }
        for item in items.prefix(limit) {
            if let raw = try? await item.loadTransferable(type: Data.self), !raw.isEmpty {
                newJpegs.append(StaffOrderReferenceMedia.normalizedJpegData(from: raw))
            }
        }
        guard !newJpegs.isEmpty else { return }
        if createdOrderId > 0 {
            await uploadPostCreatedRefPhotos(newJpegs, orderId: createdOrderId)
        } else {
            stagedReferenceJpegs.append(contentsOf: newJpegs.prefix(max(0, 6 - stagedReferenceJpegs.count)))
        }
    }

    private func uploadPostCreatedRefPhotos(_ jpegs: [Data], orderId: Int) async {
        guard orderId > 0, !jpegs.isEmpty else { return }
        isUploadingRefPhotos = true
        errorText = nil
        defer { isUploadingRefPhotos = false }

        for (idx, data) in jpegs.enumerated() where uploadedPostCreateCount < 6 {
            do {
                _ = try await StaffAPIClient.shared.uploadMultipart(
                    "jobs/order/\(orderId)/reference-images",
                    fields: ["order_id": "\(orderId)"],
                    fileField: "image",
                    fileName: "walkin_ref_\(orderId)_\(Int(Date().timeIntervalSince1970))_\(idx).jpg",
                    mimeType: "image/jpeg",
                    fileData: data
                )
                uploadedPostCreateCount += 1
            } catch {
                errorText = (error as? StaffApiError)?.message ?? "Could not upload reference photo."
            }
        }
    }

    private func extractCreatedOrderId(from res: [String: Any]) -> Int {
        let orderDict = res.dict("order") ?? res.dict("booking") ?? res.dict("data") ?? [:]
        return [
            orderDict.int("id"),
            orderDict.int("order_id"),
            res.int("order_id"),
            res.int("id")
        ].first(where: { $0 > 0 }) ?? 0
    }

    private func createWalkInBooking() async {
        isSubmitting = true
        errorText = nil
        defer { isSubmitting = false }

        let dfDate = DateFormatter()
        dfDate.dateFormat = "yyyy-MM-dd"
        let dfTime = DateFormatter()
        dfTime.dateFormat = "HH:mm"

        var body: [String: Any] = [
            "customer_name": customerName.trimmingCharacters(in: .whitespacesAndNewlines),
            "customer_phone": customerPhone.trimmingCharacters(in: .whitespacesAndNewlines),
            "date": dfDate.string(from: appointmentDate),
            "time_slot": dfTime.string(from: appointmentDate),
            "booking_type": isHomeService ? "home" : "salon",
            "address": isHomeService ? addressText : "Walk-In Salon Studio",
            "note": notes
        ]
        if selectedServiceId > 0 {
            body["service_id"] = selectedServiceId
            body["service_ids"] = [selectedServiceId]
        }
        if let p = Double(customPrice), p > 0 {
            body["price"] = p
            body["total"] = p
        }

        if let res = try? await StaffAPIClient.shared.post("staff/bookings", body: body) {
            let newOid = extractCreatedOrderId(from: res)
            if !stagedReferenceJpegs.isEmpty && newOid > 0 {
                await uploadPostCreatedRefPhotos(Array(stagedReferenceJpegs.prefix(6)), orderId: newOid)
                onCreated?(res)
                dismiss()
            } else if newOid > 0 {
                createdBookingResponse = res
                createdOrderId = newOid
            } else {
                onCreated?(res)
                dismiss()
            }
        } else {
            errorText = "Unable to create booking right now. Please check client details and try again."
        }
    }
}

// MARK: - 11. Custom Quotes, Bids, Q&A Leads + Partner CRM Gateway (`StaffLeadsQAView`)

struct StaffLeadsQAView: View {
    @Environment(StaffAuthStore.self) private var auth
    var hideCrmGatewayBanner: Bool = false

    init(hideCrmGatewayBanner: Bool = false) {
        self.hideCrmGatewayBanner = hideCrmGatewayBanner
    }

    @State private var quotes: [[String: Any]] = []
    @State private var isLoading = true
    @State private var biddingQuote: [String: Any]?
    @State private var bidAmount = ""
    @State private var bidNote = ""
    @State private var activeLeadChat: StaffChatConversationItem?
    @State private var statusBanner: String?

    var body: some View {
        VStack(spacing: 0) {
            if !hideCrmGatewayBanner {
                NavigationLink(destination: StaffCrmView()) {
                    HStack(spacing: 12) {
                        Image(systemName: "sparkles.rectangle.stack.fill")
                            .font(.title3)
                            .foregroundStyle(.black)
                            .frame(width: 38, height: 38)
                            .background(StaffTheme.gold)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Partner Omnichannel CRM & AI Sales Closer")
                                .font(.caption.weight(.heavy))
                                .foregroundStyle(StaffTheme.ink)
                            Text("Manage WhatsApp, IG DM & FB Messenger ad leads (LIP-CUST-XXXX)")
                                .font(.caption2)
                                .foregroundStyle(StaffTheme.textMuted)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffTheme.gold)
                    }
                    .padding(14)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(StaffTheme.gold.opacity(0.45), lineWidth: 1))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
            }

            if isLoading {
                Spacer()
                ProgressView().tint(StaffTheme.rose)
                Spacer()
            } else if quotes.isEmpty {
                Spacer()
                VStack(spacing: 12) {
                    Image(systemName: "text.bubble.fill")
                        .font(.system(size: 42))
                        .foregroundStyle(StaffTheme.textMuted)
                    Text("No Open Client Quote Requests")
                        .font(.headline)
                        .foregroundStyle(StaffTheme.ink)
                    Text("Custom bridal, event, and group beauty requests in your UAE zones will appear here.")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 36)
                }
                Spacer()
            } else {
                List {
                    if let banner = statusBanner {
                        Text(banner)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffTheme.emerald)
                            .listRowBackground(StaffTheme.surface)
                    }

                    ForEach(Array(quotes.enumerated()), id: \.offset) { _, q in
                        quoteCardRow(q)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StaffTheme.background.ignoresSafeArea())
        .navigationTitle("Leads, Quotes & Bids")
        .navigationDestination(item: $activeLeadChat) { conv in
            StaffChatThreadView(conversation: conv)
        }
        .sheet(isPresented: Binding(
            get: { biddingQuote != nil },
            set: { if !$0 { biddingQuote = nil } }
        )) {
            if let quote = biddingQuote {
                NavigationStack {
                    Form {
                        Section("Submit Custom Bid") {
                            TextField("Offer Amount (AED)", text: $bidAmount)
                                .keyboardType(.decimalPad)
                            TextField("Proposal Message", text: $bidNote, axis: .vertical)
                                .lineLimit(3...5)
                        }
                        Section {
                            Button("Submit Bid") {
                                Task {
                                    let qid = quote.int("id")
                                    let myUid = auth.user?.id ?? StaffSessionStore.shared.userId
                                    _ = try? await StaffAPIClient.shared.post("bid/\(qid)/bid/\(myUid)", body: [
                                        "amount": Double(bidAmount) ?? 0,
                                        "price": Double(bidAmount) ?? 0,
                                        "message": bidNote,
                                        "note": bidNote
                                    ])
                                    biddingQuote = nil
                                    statusBanner = "Submitted AED \(bidAmount) bid on quote #\(qid)!"
                                    await loadQuotes()
                                }
                            }
                        }
                    }
                    .navigationTitle("Place Bid")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Cancel") { biddingQuote = nil }
                        }
                    }
                }
                .presentationDetents([.medium])
            }
        }
        .task {
            await loadQuotes()
        }
    }

    @ViewBuilder
    private func quoteCardRow(_ q: [String: Any]) -> some View {
        let qid = q.int("id")
        let clientId = q.int("user_id", fallback: q.int("customer_id"))
        let clientName = StaffAddressBuilder.resolveCustomerName(q)
        let status = q.string("status", fallback: "Pending")
        let titleText = q.string("service_name", fallback: q.string("title", fallback: "Custom Beauty Quote #\(qid)"))
        let detail = q.string("description", fallback: q.string("notes"))

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(titleText)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(StaffTheme.ink)
                Spacer()
                Text(status.uppercased())
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(StaffTheme.gold)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(StaffTheme.gold.opacity(0.16))
                    .clipShape(Capsule())
            }

            Text("Client: \(clientName) • \(StaffAddressBuilder.buildFullCustomerAddress(q))")
                .font(.caption)
                .foregroundStyle(StaffTheme.textMuted)

            if !detail.isEmpty {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(StaffTheme.ink.opacity(0.9))
            }

            HStack(spacing: 8) {
                Button {
                    biddingQuote = q
                    bidAmount = q.string("budget", fallback: "250")
                    bidNote = "Available at your preferred time with sterile luxury salon kit included."
                } label: {
                    Label("Send Custom Bid", systemImage: "tag.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(StaffTheme.gold)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    Task {
                        _ = try? await StaffAPIClient.shared.post("quotes/update-status", body: [
                            "quote_id": qid,
                            "id": qid,
                            "status": "accepted"
                        ])
                        statusBanner = "Accepted quote #\(qid)!"
                        await loadQuotes()
                    }
                } label: {
                    Text("Accept")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(StaffTheme.emerald)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                if clientId > 0 {
                    Button {
                        Task {
                            activeLeadChat = await StaffChatResolution.openDirectChat(
                                targetUserId: clientId,
                                fallbackTitle: clientName,
                                role: "customer"
                            )
                        }
                    } label: {
                        Image(systemName: "bubble.left.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(8)
                            .background(StaffTheme.rose)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.vertical, 6)
        .listRowBackground(StaffTheme.surface)
    }

    private func loadQuotes() async {
        isLoading = true
        defer { isLoading = false }
        if let res = try? await StaffAPIClient.shared.get("getStaffQuotes") {
            let raw = res.dictArray("quotes").isEmpty ? res.dictArray("data") : res.dictArray("quotes")
            quotes = raw.filter { StaffBeautyCatalog.isBeautyService($0) }
        }
    }
}
