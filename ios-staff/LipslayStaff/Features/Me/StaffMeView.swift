import SwiftUI
import PhotosUI
import LocalAuthentication
import CryptoKit
import UIKit

struct StaffMeView: View {
    @Environment(StaffAuthStore.self) private var auth
    @ObservedObject private var session = StaffSessionStore.shared
    @ObservedObject private var themeManager = StaffThemeManager.shared

    // Profile & Storefront state
    @State private var isOnline = StaffSessionStore.shared.isOnline
    @State private var onlineErrorBanner: String? = nil
    @State private var coverUrl = ""
    @State private var bio = ""
    @State private var tagline = ""
    @State private var cityEmirate = "Dubai"
    @State private var genderScope = "Ladies Only"
    @State private var minOrderAED = "100"
    @State private var companyName = ""
    @State private var experienceYears = "5"
    @State private var languages = "English, Arabic"
    @State private var ratingText = "5.0"
    @State private var reviewsCount = 0
    @State private var approvalStatus = "Approved"
    @State private var completenessPercent = 85

    // Portfolio Grid on Me Screen
    @State private var portfolioTab = "Photos"
    @State private var galleryItems: [[String: Any]] = []
    @State private var ownReels: [[String: Any]] = []
    @State private var selectedPortfolioPhoto: PhotosPickerItem?
    @State private var isUploadingPortfolio = false
    @State private var showPortfolioCameraStudio = false

    // Avatar & 16:9 Cover Upload
    @State private var selectedAvatarItem: PhotosPickerItem?
    @State private var selectedCoverItem: PhotosPickerItem?

    // Sheets & Dialogs
    @State private var showEditProfileSheet = false
    @State private var showPublicProfileSheet = false
    @State private var showChecklistSheet = false
    @State private var showNotificationsSheet = false
    @State private var showSettingsSheet = false
    @State private var showLogoutConfirm = false
    @State private var showDeleteConfirm = false
    @State private var showDeleteErrorAlert = false
    @State private var showUploadReelSheet = false
    @State private var showReelLegalGateSheet = false
    @State private var isCheckingReelLegalStatus = false
    @State private var showAddBookingSheet = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    googleBusinessProfileHeaderCard
                    if let onlineErr = onlineErrorBanner {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.white)
                            Text(onlineErr)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                            Spacer()
                            Button {
                                onlineErrorBanner = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                        }
                        .padding(12)
                        .background(StaffPalette.danger)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    quickActionCircularGridCard
                    portfolioAndReelsSection
                    quickAppearanceCard
                    accountDangerSection
                }
                .padding(16)
                .padding(.bottom, 30)
            }
            .background(StaffTheme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .refreshable {
                await loadMeProfile()
            }
            .sheet(isPresented: $showEditProfileSheet) {
                StaffEditProfileSheet {
                    Task { await loadMeProfile() }
                }
                .environment(StaffAuthStore.shared)
            }
            .sheet(isPresented: $showPublicProfileSheet) {
                StaffPublicProfilePreviewSheet(
                    coverUrl: coverUrl,
                    bio: bio,
                    tagline: tagline,
                    cityEmirate: cityEmirate,
                    genderScope: genderScope,
                    minOrderAED: minOrderAED,
                    languages: languages,
                    ratingText: ratingText,
                    reviewsCount: reviewsCount,
                    galleryItems: galleryItems,
                    ownReels: ownReels
                )
                .environment(StaffAuthStore.shared)
            }
            .sheet(isPresented: $showChecklistSheet) {
                StaffStorefrontChecklistSheet(completenessPercent: completenessPercent)
            }
            .sheet(isPresented: $showNotificationsSheet) {
                StaffNotificationsSheet()
                    .environment(StaffAuthStore.shared)
            }
            .sheet(isPresented: $showSettingsSheet) {
                StaffAccountSettingsSheet()
                    .environment(StaffAuthStore.shared)
            }
            .sheet(isPresented: $showUploadReelSheet) {
                StaffUploadReelSheet {
                    Task { await loadMeProfile() }
                }
            }
            .sheet(isPresented: $showReelLegalGateSheet) {
                StaffReelsCreatorPolicyGateSheet {
                    showUploadReelSheet = true
                }
            }
            .sheet(isPresented: $showAddBookingSheet) {
                StaffAddBookingSheet { _ in
                    Task { await loadMeProfile() }
                }
            }
            .fullScreenCover(isPresented: $showPortfolioCameraStudio) {
                StaffCameraStudioSheet(title: "Portfolio Camera Studio", mode: .photoAndVideo, allowViewOnceToggle: false) { captured in
                    Task {
                        isUploadingPortfolio = true
                        let endpoint = captured.isVideo ? "staff/gallery/video" : "staff/gallery/upload"
                        _ = try? await StaffAPIClient.shared.uploadMultipart(
                            endpoint,
                            fields: [
                                "title": "Salon Portfolio",
                                "media_type": captured.isVideo ? "video" : "photo",
                                "is_public": "1"
                            ],
                            fileField: captured.isVideo ? "video" : "image",
                            fileName: captured.fileName,
                            mimeType: captured.mimeType,
                            fileData: captured.data
                        )
                        isUploadingPortfolio = false
                        await loadMeProfile()
                    }
                }
            }
            .confirmationDialog(
                "Sign Out of Lipslay Staff?",
                isPresented: $showLogoutConfirm,
                titleVisibility: .visible
            ) {
                Button("Set Offline & Sign Out", role: .destructive) {
                    Task {
                        StaffLocationTracker.shared.stopAllTracking()
                        await auth.performGracefulLogout()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your storefront will be set to Offline so clients don't dispatch live bookings while you're signed out.")
            }
            .alert("Delete Account Permanently?", isPresented: $showDeleteConfirm) {
                Button("Cancel", role: .cancel) {}
                Button("Delete Account", role: .destructive) {
                    Task {
                        let ok = await auth.deleteAccount()
                        if ok {
                            StaffLocationTracker.shared.stopAllTracking()
                        } else {
                            showDeleteErrorAlert = true
                        }
                    }
                }
            } message: {
                Text("This permanently deletes your Lipslay Staff & Partner account and associated storefront data.")
            }
            .alert("Account Deletion Failed", isPresented: $showDeleteErrorAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(auth.deleteAccountError ?? "Unable to delete account right now. Please check your internet connection and try again.")
            }
            .onChange(of: session.isOnline) { _, newVal in
                if isOnline != newVal {
                    isOnline = newVal
                }
            }
            .task {
                isOnline = session.isOnline
                await loadMeProfile()
            }
        }
    }

    // MARK: - 1. Unified Business Profile + 16:9 Cover Banner Header Card
    private var googleBusinessProfileHeaderCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                ZStack(alignment: .bottomTrailing) {
                    if !coverUrl.isEmpty, let url = URL(string: StaffMediaURL.resolve(coverUrl)) {
                        AsyncImage(url: url) { img in
                            img.resizable().scaledToFill()
                        } placeholder: {
                            LinearGradient(colors: [StaffTheme.rose.opacity(0.65), StaffTheme.surfaceElevated], startPoint: .topLeading, endPoint: .bottomTrailing)
                        }
                        .frame(height: 158)
                        .clipped()
                    } else {
                        LinearGradient(
                            colors: [Color(red: 0.55, green: 0.08, blue: 0.25), StaffTheme.surfaceElevated],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .frame(height: 158)
                    }

                    PhotosPicker(selection: $selectedCoverItem, matching: .images) {
                        Label("16:9 Cover", systemImage: "crop")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.62))
                            .clipShape(Capsule())
                            .padding(10)
                    }
                    .onChange(of: selectedCoverItem) { _, item in
                        guard let item else { return }
                        Task {
                            if let data = try? await item.loadTransferable(type: Data.self) {
                                let cropped = Self.cropImageDataTo16By9(data) ?? data
                                await uploadCoverImage(data: cropped)
                            }
                            selectedCoverItem = nil
                        }
                    }
                }

                // Top-Right Controls: Online Switch + Walk-In + Bell + Gear
                HStack(spacing: 8) {
                    Button {
                        Task { await toggleOnlineStatus() }
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(isOnline ? StaffTheme.emerald : Color.gray)
                                .frame(width: 7, height: 7)
                            Text(isOnline ? "Online" : "Offline")
                                .font(.caption2.weight(.heavy))
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.55))
                        .clipShape(Capsule())
                    }

                    Button {
                        showAddBookingSheet = true
                    } label: {
                        Image(systemName: "calendar.badge.plus")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffTheme.gold)
                            .frame(width: 32, height: 32)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Circle())
                    }

                    Button {
                        showNotificationsSheet = true
                    } label: {
                        Image(systemName: "bell.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Circle())
                    }

                    Button {
                        showSettingsSheet = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Circle())
                    }
                }
                .padding(10)
            }

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .bottom, spacing: 14) {
                    PhotosPicker(selection: $selectedAvatarItem, matching: .images) {
                        ZStack(alignment: .bottomTrailing) {
                            StaffAvatarView(url: auth.user?.avatar, name: auth.user?.name ?? "Staff", size: 78)
                                .overlay(Circle().stroke(StaffTheme.surface, lineWidth: 4))
                            Image(systemName: "camera.circle.fill")
                                .font(.title3)
                                .foregroundStyle(StaffTheme.gold)
                                .background(Circle().fill(StaffTheme.background))
                        }
                    }
                    .offset(y: -28)
                    .padding(.bottom, -28)
                    .onChange(of: selectedAvatarItem) { _, item in
                        guard let item else { return }
                        Task {
                            if let data = try? await item.loadTransferable(type: Data.self) {
                                await uploadAvatarImage(data: data)
                            }
                            selectedAvatarItem = nil
                        }
                    }

                    Spacer()

                    Button {
                        showPublicProfileSheet = true
                    } label: {
                        Label("Storefront Preview", systemImage: "eye.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(StaffTheme.gold)
                            .clipShape(Capsule())
                    }

                    Button {
                        showEditProfileSheet = true
                    } label: {
                        Label("Edit", systemImage: "pencil")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(StaffTheme.surfaceElevated)
                            .clipShape(Capsule())
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(auth.user?.name ?? "Salon Specialist")
                            .font(.title3.weight(.heavy))
                            .foregroundStyle(StaffTheme.ink)
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(StaffTheme.gold)
                            .font(.subheadline)
                        Text(approvalStatus.uppercased())
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(StaffTheme.emerald)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(StaffTheme.emerald.opacity(0.15))
                            .clipShape(Capsule())
                    }

                    Button {
                        showEditProfileSheet = true
                    } label: {
                        HStack(spacing: 5) {
                            Text(auth.user?.designation ?? "Senior Beauty Specialist")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(StaffTheme.gold)
                            Text("• \(cityEmirate) • Min AED \(minOrderAED)")
                                .font(.caption2)
                                .foregroundStyle(StaffTheme.textMuted)
                            Image(systemName: "pencil.line")
                                .font(.caption2)
                                .foregroundStyle(StaffTheme.textMuted)
                        }
                    }

                    if !tagline.isEmpty {
                        Text(tagline)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(StaffTheme.ink.opacity(0.9))
                            .lineLimit(1)
                    }

                    if !bio.isEmpty {
                        Text(bio)
                            .font(.caption)
                            .foregroundStyle(StaffTheme.textMuted)
                            .lineLimit(2)
                    }
                }

                HStack(spacing: 10) {
                    NavigationLink(destination: StaffReviewsListView()) {
                        HStack(spacing: 4) {
                            Image(systemName: "star.fill").foregroundStyle(StaffTheme.amber)
                            Text(ratingText).fontWeight(.heavy).foregroundStyle(StaffTheme.ink)
                            Text("(\(reviewsCount))").foregroundStyle(StaffTheme.textMuted)
                        }
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(StaffTheme.surfaceElevated)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        showChecklistSheet = true
                    } label: {
                        HStack(spacing: 6) {
                            ProgressView(value: Double(completenessPercent), total: 100)
                                .tint(StaffTheme.emerald)
                                .frame(width: 50)
                            Text("\(completenessPercent)% Ready")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(StaffTheme.emerald)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(StaffTheme.surfaceElevated)
                        .clipShape(Capsule())
                    }

                    Spacer()

                    Button {
                        showSettingsSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "faceid")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(StaffTheme.gold)
                            Text("Keychain")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(StaffTheme.textMuted)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(StaffTheme.surfaceElevated)
                        .clipShape(Capsule())
                    }
                }
            }
            .padding(16)
        }
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(StaffTheme.border, lineWidth: 1))
    }

    // MARK: - 2. 4-Column Circular Quick-Action Icon Grid (Includes Partner Omnichannel CRM + Grow Suite)
    private var quickActionCircularGridCard: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Business & Storefront Console")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(StaffTheme.ink)
                Spacer()
                Text("16 Pro Tools")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(StaffTheme.gold)
            }

            LazyVGrid(columns: columns, spacing: 16) {
                NavigationLink(destination: StaffCrmView()) {
                    circularHubIcon(title: "Partner CRM", icon: "sparkles.rectangle.stack.fill", color: StaffTheme.gold)
                }
                .buttonStyle(.plain)

                NavigationLink(destination: StaffServicesManageView()) {
                    circularHubIcon(title: "Services", icon: "sparkles", color: StaffTheme.rose)
                }
                .buttonStyle(.plain)

                NavigationLink(destination: StaffScheduleHubView()) {
                    circularHubIcon(title: "Schedule", icon: "calendar.badge.clock", color: StaffTheme.emerald)
                }
                .buttonStyle(.plain)

                NavigationLink(destination: StaffZonesManageView()) {
                    circularHubIcon(title: "Zones", icon: "map.fill", color: .cyan)
                }
                .buttonStyle(.plain)

                NavigationLink(destination: StaffWalletManageView()) {
                    circularHubIcon(title: "Wallet", icon: "creditcard.fill", color: StaffTheme.emerald)
                }
                .buttonStyle(.plain)

                NavigationLink(destination: StaffRewardsAffiliateView()) {
                    circularHubIcon(title: "Power Pass", icon: "bolt.shield.fill", color: StaffTheme.gold)
                }
                .buttonStyle(.plain)

                NavigationLink(destination: StaffBoostGrowView()) {
                    circularHubIcon(title: "Grow Suite", icon: "megaphone.fill", color: StaffTheme.rose)
                }
                .buttonStyle(.plain)

                NavigationLink(destination: StaffPortfolioGridView()) {
                    circularHubIcon(title: "Portfolio", icon: "photo.on.rectangle.angled", color: .purple)
                }
                .buttonStyle(.plain)

                NavigationLink(destination: StaffProductsShopView()) {
                    circularHubIcon(title: "Products", icon: "shippingbox.fill", color: .orange)
                }
                .buttonStyle(.plain)

                NavigationLink(destination: StaffDriversManageView()) {
                    circularHubIcon(title: "Drivers", icon: "car.2.fill", color: .cyan)
                }
                .buttonStyle(.plain)

                NavigationLink(destination: StaffLeadsQAView()) {
                    circularHubIcon(title: "Quotes & Bids", icon: "bolt.horizontal.circle.fill", color: StaffTheme.gold)
                }
                .buttonStyle(.plain)

                NavigationLink(destination: StaffKYCDocsView()) {
                    circularHubIcon(title: "KYC Docs", icon: "doc.badge.gearshape.fill", color: StaffTheme.emerald)
                }
                .buttonStyle(.plain)

                NavigationLink(destination: StaffReviewsListView()) {
                    circularHubIcon(title: "Reviews", icon: "star.bubble.fill", color: StaffTheme.amber)
                }
                .buttonStyle(.plain)

                NavigationLink(destination: StaffAgencyTeamView()) {
                    circularHubIcon(title: "Team & Agency", icon: "person.2.wave.2.fill", color: .cyan)
                }
                .buttonStyle(.plain)

                NavigationLink(destination: StaffCareerCvStudioView()) {
                    circularHubIcon(title: "Career & CV", icon: "doc.text.magnifyingglass", color: StaffTheme.emerald)
                }
                .buttonStyle(.plain)

                NavigationLink(destination: StaffOnboardingWizardView()) {
                    circularHubIcon(title: "Activation", icon: "checkmark.shield.fill", color: StaffTheme.gold)
                }
                .buttonStyle(.plain)

                Button {
                    showAddBookingSheet = true
                } label: {
                    circularHubIcon(title: "+ Walk-In", icon: "calendar.badge.plus", color: StaffTheme.rose)
                }
                .buttonStyle(.plain)

                Button {
                    showChecklistSheet = true
                } label: {
                    circularHubIcon(title: "Checklist", icon: "checklist.checked", color: StaffTheme.gold)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(StaffTheme.border, lineWidth: 1))
    }

    private func circularHubIcon(title: String, icon: String, color: Color) -> some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(color.opacity(0.16))
                    .frame(width: 50, height: 50)
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(color)
            }
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(StaffTheme.ink)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 3. Portfolio, Photos & Reels Studio Grid
    private var portfolioAndReelsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Portfolio, Photos & Reels")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(StaffTheme.ink)
                Spacer()

                Button {
                    showPortfolioCameraStudio = true
                } label: {
                    Image(systemName: "camera.aperture")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)
                        .padding(7)
                        .background(StaffTheme.surfaceElevated)
                        .clipShape(Circle())
                }

                if portfolioTab == "Photos" {
                    PhotosPicker(selection: $selectedPortfolioPhoto, matching: .images) {
                        Label(isUploadingPortfolio ? "Uploading..." : "Add Photo", systemImage: "plus.circle.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(StaffTheme.gold)
                            .clipShape(Capsule())
                    }
                    .onChange(of: selectedPortfolioPhoto) { _, item in
                        guard let item else { return }
                        Task {
                            if let data = try? await item.loadTransferable(type: Data.self) {
                                await uploadPortfolioPhoto(data: data)
                            }
                            selectedPortfolioPhoto = nil
                        }
                    }
                } else {
                    Button {
                        if StaffSessionStore.shared.legalAccepted {
                            showUploadReelSheet = true
                        } else if !isCheckingReelLegalStatus {
                            isCheckingReelLegalStatus = true
                            Task {
                                let accepted = await StaffLegalPolicyService.resolveAccepted()
                                isCheckingReelLegalStatus = false
                                if accepted {
                                    showUploadReelSheet = true
                                } else {
                                    showReelLegalGateSheet = true
                                }
                            }
                        }
                    } label: {
                        Label(isCheckingReelLegalStatus ? "Checking..." : "Post Reel", systemImage: "video.badge.plus")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(StaffTheme.rose)
                            .clipShape(Capsule())
                    }
                    .disabled(isCheckingReelLegalStatus)
                }
            }

            HStack(spacing: 8) {
                ForEach(["Photos", "Reels"], id: \.self) { tab in
                    let active = portfolioTab == tab
                    Button {
                        portfolioTab = tab
                    } label: {
                        Text(tab == "Photos" ? "Portfolio Photos (\(galleryItems.count))" : "My Reels (\(ownReels.count))")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(active ? .white : StaffTheme.textMuted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(active ? StaffTheme.rose : StaffTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
            }

            let items = portfolioTab == "Photos" ? galleryItems : ownReels
            if items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: portfolioTab == "Photos" ? "photo.stack.fill" : "film.stack.fill")
                        .font(.title2)
                        .foregroundStyle(StaffTheme.textMuted)
                    Text("No \(portfolioTab.lowercased()) uploaded yet")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StaffTheme.ink)
                    Text("Upload before/after work to build trust on your customer storefront.")
                        .font(.caption2)
                        .foregroundStyle(StaffTheme.textMuted)
                }
                .frame(maxWidth: .infinity)
                .padding(22)
                .background(StaffTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: 14))
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(Array(items.prefix(9).enumerated()), id: \.offset) { _, item in
                        let imgPath = item.string("image_url", fallback: item.string("thumbnail_url", fallback: item.string("image", fallback: item.string("url"))))
                        ZStack(alignment: .topTrailing) {
                            if !imgPath.isEmpty, let url = URL(string: StaffMediaURL.resolve(imgPath)) {
                                AsyncImage(url: url) { img in
                                    img.resizable().scaledToFill()
                                } placeholder: {
                                    StaffTheme.surfaceElevated
                                }
                                .frame(height: 105)
                                .clipped()
                            } else {
                                ZStack {
                                    StaffTheme.surfaceElevated
                                    Image(systemName: portfolioTab == "Photos" ? "photo" : "play.circle.fill")
                                        .foregroundStyle(StaffTheme.gold)
                                }
                                .frame(height: 105)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
            }

            NavigationLink(destination: StaffPortfolioGridView()) {
                HStack {
                    Text("Open Full Portfolio Studio (Visibility, Pin Cover & 720p Videos)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(StaffTheme.gold)
                    Spacer()
                    Image(systemName: "arrow.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(StaffTheme.gold)
                }
                .padding(.top, 4)
            }
        }
        .padding(16)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(StaffTheme.border, lineWidth: 1))
    }

    // MARK: - 4. Quick Appearance & Sign Out / Delete Account
    private var quickAppearanceCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("App Theme", systemImage: "circle.lefthalf.filled")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(StaffTheme.ink)
                Spacer()
                Button {
                    showSettingsSheet = true
                } label: {
                    Text("All Settings")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(StaffTheme.gold)
                }
            }

            Picker("Theme", selection: $themeManager.mode) {
                Text("System").tag(StaffThemeMode.system)
                Text("Light").tag(StaffThemeMode.light)
                Text("Dark").tag(StaffThemeMode.dark)
            }
            .pickerStyle(.segmented)
        }
        .padding(14)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))
    }

    private var accountDangerSection: some View {
        VStack(spacing: 10) {
            Button {
                showLogoutConfirm = true
            } label: {
                HStack {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                    Text("Sign Out")
                        .fontWeight(.bold)
                }
                .foregroundStyle(StaffTheme.ink)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(StaffTheme.border, lineWidth: 1))
            }

            Button {
                showDeleteConfirm = true
            } label: {
                Text("Request Permanent Account Deletion")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red.opacity(0.85))
                    .padding(.vertical, 6)
            }
        }
    }

    // MARK: - 16:9 Cover Aspect Cropper & API Helpers

    private static func cropImageDataTo16By9(_ rawData: Data) -> Data? {
        guard let image = UIImage(data: rawData), let cg = image.cgImage else { return nil }
        let width = CGFloat(cg.width)
        let height = CGFloat(cg.height)
        guard width > 0, height > 0 else { return nil }

        let targetAspect: CGFloat = 16.0 / 9.0
        let currentAspect = width / height
        var cropRect: CGRect

        if currentAspect > targetAspect {
            let newWidth = height * targetAspect
            let xOffset = (width - newWidth) / 2.0
            cropRect = CGRect(x: xOffset, y: 0, width: newWidth, height: height)
        } else {
            let newHeight = width / targetAspect
            let yOffset = (height - newHeight) / 2.0
            cropRect = CGRect(x: 0, y: yOffset, width: width, height: newHeight)
        }

        guard let croppedCg = cg.cropping(to: cropRect.integral) else { return nil }
        let croppedImg = UIImage(cgImage: croppedCg, scale: image.scale, orientation: image.imageOrientation)
        return croppedImg.jpegData(compressionQuality: 0.88)
    }

    private func loadMeProfile() async {
        let uid = auth.user?.id ?? 0
        if let res = try? await StaffAPIClient.shared.get("staff/profile", query: ["user_id": "\(uid)"]),
                  !res.bool("pending_approval") {
            let d = res.dict("data") ?? res.dict("staff") ?? res
            hydrateHeaderFields(from: d, pendingApproval: false)
        } else if let res = try? await StaffAPIClient.shared.get("getStaffProfile", query: ["user_id": "\(uid)"]) {
            let d = res.dict("data") ?? res.dict("staff") ?? res
            hydrateHeaderFields(from: d, pendingApproval: res.bool("pending_approval"))
        }

        if let stRes = try? await StaffAPIClient.shared.get("staff/storefront-status") {
            let sd = stRes.dict("data") ?? stRes
            let pct = sd.int("completeness_percent", fallback: sd.int("completeness", fallback: completenessPercent))
            if pct > 0 { completenessPercent = pct }
            if sd["is_online"] != nil && !stRes.bool("pending_approval") {
                let srvOnline = sd.bool("is_online")
                isOnline = srvOnline
                StaffSessionStore.shared.isOnline = srvOnline
            }
        }

        if let appRes = try? await StaffAPIClient.shared.get("staff/approval-status") {
            if appRes.bool("pending_approval") {
                approvalStatus = "Pending Review"
            } else if let s = appRes["status"] as? String, !s.isEmpty {
                approvalStatus = s
            } else if let ds = appRes.dict("data")?["status"] as? String, !ds.isEmpty {
                approvalStatus = ds
            }
        }
        if galleryItems.isEmpty, let galRes = try? await StaffAPIClient.shared.get("staff/gallery") {
            galleryItems = galRes.dictArray("gallery").isEmpty ? galRes.dictArray("data") : galRes.dictArray("gallery")
        }
        if let reelRes = try? await StaffAPIClient.shared.get("staff/reels", query: ["scope": "own"]) {
            ownReels = reelRes.dictArray("reels").isEmpty ? reelRes.dictArray("data") : reelRes.dictArray("reels")
        }
    }

    private func hydrateHeaderFields(from d: [String: Any], pendingApproval: Bool) {
        coverUrl = d.string("cover_image", fallback: d.string("banner", fallback: coverUrl))
        bio = d.string("bio", fallback: d.string("about", fallback: bio))
        tagline = d.string("sub_title", fallback: d.string("tagline", fallback: tagline))
        let city = d.string("city", fallback: d.string("emirate"))
        if !city.isEmpty { cityEmirate = city }
        let gScope = d.string("gender_scope", fallback: d.string("client_gender"))
        if !gScope.isEmpty { genderScope = gScope }
        let minOrd = d.string("min_order_amount", fallback: d.string("min_order"))
        if !minOrd.isEmpty { minOrderAED = minOrd }
        companyName = d.string("company_name", fallback: d.string("salon_name", fallback: companyName))
        let exp = d.string("experience_years", fallback: d.string("experience"))
        if !exp.isEmpty { experienceYears = exp }
        let lang = d.string("languages", fallback: d.string("spoken_languages"))
        if !lang.isEmpty { languages = lang }
        ratingText = d.string("rating", fallback: ratingText)
        reviewsCount = d.int("reviews_count", fallback: d.int("total_reviews", fallback: reviewsCount))
        if d["is_online"] != nil && !pendingApproval {
            let srvOnline = d.bool("is_online")
            isOnline = srvOnline
            StaffSessionStore.shared.isOnline = srvOnline
        }
        let gal = d.dictArray("gallery").isEmpty ? d.dictArray("portfolio") : d.dictArray("gallery")
        if !gal.isEmpty { galleryItems = gal }
    }

    private func toggleOnlineStatus() async {
        onlineErrorBanner = nil
        let previous = isOnline
        let next = !previous
        let clockedIn = UserDefaults.standard.bool(forKey: "staff_clocked_in")

        isOnline = next
        StaffSessionStore.shared.isOnline = next
        StaffLocationTracker.shared.setDutyStatus(isOnlineOrOnShift: next || clockedIn)

        do {
            _ = try await StaffAPIClient.shared.post("staff/online", body: [
                "is_online": next,
                "online": next ? 1 : 0
            ])
        } catch {
            isOnline = previous
            StaffSessionStore.shared.isOnline = previous
            StaffLocationTracker.shared.setDutyStatus(isOnlineOrOnShift: previous || clockedIn)
            onlineErrorBanner = (error as? StaffApiError)?.message
                ?? "Could not update online status. Please check your connection and try again."
        }
    }

    private func uploadAvatarImage(data: Data) async {
        let uid = auth.user?.id ?? 0
        if let res = try? await StaffAPIClient.shared.uploadMultipart(
            "updateUser",
            fields: ["user_id": "\(uid)", "name": auth.user?.name ?? ""],
            fileField: "image",
            fileName: "avatar_\(uid).jpg",
            mimeType: "image/jpeg",
            fileData: data
        ) {
            let u = res.dict("user") ?? res.dict("data") ?? res
            let newAvatar = u.string("image", fallback: u.string("avatar"))
            if !newAvatar.isEmpty, var current = auth.user {
                current.avatar = newAvatar
                auth.updateUser(current)
            }
        }
    }

    private func uploadCoverImage(data: Data) async {
        let uid = auth.user?.id ?? 0
        if let res = try? await StaffAPIClient.shared.uploadMultipart(
            "updateUser",
            fields: ["user_id": "\(uid)", "aspect_ratio": "16:9"],
            fileField: "cover_image",
            fileName: "cover_16x9_\(uid).jpg",
            mimeType: "image/jpeg",
            fileData: data
        ) {
            let u = res.dict("user") ?? res.dict("data") ?? res
            let newCover = u.string("cover_image", fallback: u.string("banner"))
            if !newCover.isEmpty { coverUrl = newCover }
        }
        _ = try? await StaffAPIClient.shared.uploadMultipart(
            "staff/profile",
            fields: ["aspect_ratio": "16:9"],
            fileField: "cover_image",
            fileName: "cover_16x9_\(uid).jpg",
            mimeType: "image/jpeg",
            fileData: data
        )
        await loadMeProfile()
    }

    private func uploadPortfolioPhoto(data: Data) async {
        isUploadingPortfolio = true
        defer { isUploadingPortfolio = false }
        _ = try? await StaffAPIClient.shared.uploadMultipart(
            "staff/gallery/upload",
            fields: [
                "title": "Salon Portfolio",
                "media_type": "photo",
                "is_public": "1"
            ],
            fileField: "image",
            fileName: "portfolio_\(Int(Date().timeIntervalSince1970)).jpg",
            mimeType: "image/jpeg",
            fileData: data
        )
        await loadMeProfile()
    }
}

// MARK: - Complete Specialist & Salon Edit Profile Sheet

struct StaffEditProfileSheet: View {
    @Environment(StaffAuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    var onSaved: () -> Void

    @State private var name = ""
    @State private var designation = ""
    @State private var tagline = ""
    @State private var companyName = ""
    @State private var cityEmirate = "Dubai"
    @State private var genderScope = "Ladies Only"
    @State private var minOrderAED = "100"
    @State private var selectedDesignationGroup = "Hair & Salon Styling"
    @State private var phone = ""
    @State private var bio = ""
    @State private var experienceYears = "5"
    @State private var languages = "English, Arabic"
    @State private var instagram = ""
    @State private var safetyError: String?
    @State private var isSaving = false
    @State private var didBootstrapFields = false
    @State private var isHydratingRemote = false
    @State private var userEditedFields: Set<String> = []

    private let genderOptions = ["Ladies Only", "Gents Only", "Unisex / Family"]

    private var currentGroupRoles: [String] {
        StaffBeautyCatalog.canonicalCategoryGroups.first(where: { $0.group == selectedDesignationGroup })?.designations
            ?? StaffBeautyCatalog.canonicalCategoryGroups.first?.designations
            ?? ["Beauty Specialist"]
    }

    var body: some View {
        NavigationStack {
            Form {
                if let err = safetyError {
                    Section {
                        Text(err).font(.caption.weight(.bold)).foregroundStyle(.red)
                    }
                }

                Section("Public Storefront Identity") {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.horizontal.circle.fill")
                            .font(.caption2.weight(.bold))
                        Text("Instant update with lipslay.ae & Customer App")
                            .font(.caption2.weight(.bold))
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(StaffTheme.gold)
                    .clipShape(Capsule())

                    TextField("Full Name", text: $name)
                        .onChange(of: name) { _, _ in markEdited("name") }

                    TextField("Salon / Brand Name (optional)", text: $companyName)
                        .onChange(of: companyName) { _, _ in markEdited("company_name") }

                    TextField("Designation / Specialty (e.g. Bridal & Hair Stylist)", text: $designation)
                        .onChange(of: designation) { _, _ in markEdited("designation") }

                    TextField("Storefront Tagline (e.g. VIP Home Bridal Atelier)", text: $tagline)
                        .onChange(of: tagline) { _, _ in markEdited("tagline") }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Beauty Specialty Category")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffPalette.ink)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(StaffBeautyCatalog.canonicalCategoryGroups, id: \.group) { item in
                                    let active = selectedDesignationGroup == item.group
                                    Button {
                                        selectedDesignationGroup = item.group
                                    } label: {
                                        Text(item.group)
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(active ? .white : StaffTheme.textMuted)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(active ? StaffTheme.rose : StaffTheme.surfaceElevated)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(currentGroupRoles, id: \.self) { roleTitle in
                                    let selected = designation.caseInsensitiveCompare(roleTitle) == .orderedSame
                                    Button {
                                        userEditedFields.insert("designation")
                                        designation = roleTitle
                                    } label: {
                                        Text(roleTitle)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(selected ? .black : StaffTheme.ink)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(selected ? StaffTheme.gold : StaffTheme.surfaceElevated)
                                            .overlay(
                                                Capsule()
                                                    .stroke(StaffTheme.gold.opacity(selected ? 0 : 0.55), lineWidth: 1)
                                            )
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("UAE Booking Preferences") {
                    Picker("Primary City / Emirate", selection: $cityEmirate) {
                        ForEach(StaffConfig.uaeEmirates, id: \.self) { em in
                            Text(em).tag(em)
                        }
                    }
                    .onChange(of: cityEmirate) { _, _ in markEdited("city") }

                    Picker("Client Gender Scope", selection: $genderScope) {
                        ForEach(genderOptions, id: \.self) { g in
                            Text(g).tag(g)
                        }
                    }
                    .onChange(of: genderScope) { _, _ in markEdited("gender_scope") }

                    HStack {
                        Text("Minimum Order (AED)")
                        Spacer()
                        TextField("100", text: $minOrderAED)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                            .onChange(of: minOrderAED) { _, _ in markEdited("min_order_amount") }
                    }

                    TextField("UAE Mobile Number", text: $phone)
                        .keyboardType(.phonePad)
                        .onChange(of: phone) { _, _ in markEdited("phone") }
                }

                Section("About, Experience & Languages") {
                    TextField("Short Bio for Clients", text: $bio, axis: .vertical)
                        .lineLimit(3...5)
                        .onChange(of: bio) { _, _ in markEdited("bio") }

                    TextField("Years of Experience", text: $experienceYears)
                        .keyboardType(.numberPad)
                        .onChange(of: experienceYears) { _, _ in markEdited("experience_years") }

                    TextField("Languages Spoken (e.g. English, Arabic, Russian)", text: $languages)
                        .onChange(of: languages) { _, _ in markEdited("languages") }

                    TextField("Instagram Handle (optional)", text: $instagram)
                        .onChange(of: instagram) { _, _ in markEdited("instagram") }
                }

                Section {
                    Button {
                        Task { await saveProfile() }
                    } label: {
                        HStack {
                            Spacer()
                            Text(isSaving ? "Saving..." : "Save Storefront Profile")
                                .fontWeight(.bold)
                            Spacer()
                        }
                    }
                    .disabled(isSaving)
                }
            }
            .navigationTitle("Edit Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
            .onAppear {
                guard !didBootstrapFields else { return }
                name = auth.user?.name ?? ""
                designation = auth.user?.designation ?? "Beauty Specialist"
                phone = auth.user?.phone ?? ""
                didBootstrapFields = true
            }
            .task {
                let uid = auth.user?.id ?? StaffSessionStore.shared.userId
                var profDict: [String: Any]?
                if let res = try? await StaffAPIClient.shared.get("getStaffProfile", query: ["user_id": "\(uid)"]) {
                    profDict = res.dict("data") ?? res.dict("staff") ?? res
                } else if let res = try? await StaffAPIClient.shared.get("staffProfile", query: ["user_id": "\(uid)"]),
                          !res.bool("pending_approval") {
                    profDict = res.dict("data") ?? res.dict("staff") ?? res
                }
                guard let d = profDict else { return }
                isHydratingRemote = true
                defer { isHydratingRemote = false }

                if !userEditedFields.contains("bio"), !d.string("bio", fallback: d.string("about")).isEmpty {
                    bio = d.string("bio", fallback: d.string("about"))
                }
                if !userEditedFields.contains("tagline"), !d.string("sub_title", fallback: d.string("tagline")).isEmpty {
                    tagline = d.string("sub_title", fallback: d.string("tagline"))
                }
                if !userEditedFields.contains("company_name"), !d.string("company_name", fallback: d.string("salon_name")).isEmpty {
                    companyName = d.string("company_name", fallback: d.string("salon_name"))
                }
                if !userEditedFields.contains("city"), !d.string("city", fallback: d.string("emirate")).isEmpty {
                    cityEmirate = d.string("city", fallback: d.string("emirate"))
                }
                if !userEditedFields.contains("gender_scope"), !d.string("gender_scope", fallback: d.string("client_gender")).isEmpty {
                    genderScope = d.string("gender_scope", fallback: d.string("client_gender"))
                }
                if !userEditedFields.contains("min_order_amount"), !d.string("min_order_amount", fallback: d.string("min_order")).isEmpty {
                    minOrderAED = d.string("min_order_amount", fallback: d.string("min_order"))
                }
                if !userEditedFields.contains("experience_years"), !d.string("experience_years", fallback: d.string("experience")).isEmpty {
                    experienceYears = d.string("experience_years", fallback: d.string("experience"))
                }
                if !userEditedFields.contains("languages"), !d.string("languages", fallback: d.string("spoken_languages")).isEmpty {
                    languages = d.string("languages", fallback: d.string("spoken_languages"))
                }
                if !userEditedFields.contains("instagram"), !d.string("instagram", fallback: d.string("instagram_handle")).isEmpty {
                    instagram = d.string("instagram", fallback: d.string("instagram_handle"))
                }
                if !userEditedFields.contains("designation"), !d.string("designation").isEmpty {
                    designation = d.string("designation")
                }
                if !userEditedFields.contains("phone"), phone.isEmpty, !d.string("phone").isEmpty {
                    phone = d.string("phone")
                }
            }
        }
    }

    private func markEdited(_ key: String) {
        if !isHydratingRemote && didBootstrapFields {
            userEditedFields.insert(key)
        }
    }

    private func saveProfile() async {
        if !StaffBeautyCatalog.isBeautyOnly(designation + " " + tagline + " " + bio) {
            safetyError = "Profile specialty and bio must strictly reflect Salon, Beauty, Spa, Bridal, or Grooming services."
            return
        }
        if let violation = StaffContentSafetyFilter.validatePublicText(tagline + " " + bio) {
            safetyError = violation
            return
        }
        safetyError = nil
        isSaving = true
        defer { isSaving = false }

        let uid = auth.user?.id ?? 0
        let payload: [String: Any] = [
            "user_id": uid,
            "name": name,
            "designation": designation,
            "sub_title": tagline,
            "tagline": tagline,
            "company_name": companyName,
            "city": cityEmirate,
            "emirate": cityEmirate,
            "gender_scope": genderScope,
            "min_order_amount": Double(minOrderAED) ?? 100,
            "phone": phone,
            "bio": bio,
            "experience_years": experienceYears,
            "languages": languages,
            "instagram": instagram
        ]
        _ = try? await StaffAPIClient.shared.post("updateUser", body: payload)
        _ = try? await StaffAPIClient.shared.post("staff/profile", body: payload)

        if var u = auth.user {
            u.name = name
            u.designation = designation
            u.phone = phone
            auth.updateUser(u)
        }
        onSaved()
        dismiss()
    }
}

// MARK: - Client Reviews List View

struct StaffReviewsListView: View {
    @Environment(StaffAuthStore.self) private var auth
    @State private var reviews: [[String: Any]] = []
    @State private var isLoading = true

    var body: some View {
        Group {
            if isLoading {
                ProgressView().tint(StaffTheme.rose)
            } else if reviews.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "star.bubble.fill").font(.system(size: 42)).foregroundStyle(StaffTheme.gold)
                    Text("5.0 ★ Specialist Rating").font(.headline).foregroundStyle(StaffTheme.ink)
                    Text("Client reviews from completed bookings will appear here.").font(.caption).foregroundStyle(StaffTheme.textMuted)
                }
            } else {
                List {
                    ForEach(Array(reviews.enumerated()), id: \.offset) { _, r in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(r.string("customer_name", fallback: r.string("user_name", fallback: "Verified Client")))
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(StaffTheme.ink)
                                Spacer()
                                Text("\(r.string("rating", fallback: "5.0")) ★")
                                    .font(.caption.weight(.heavy))
                                    .foregroundStyle(StaffTheme.amber)
                            }
                            Text(r.string("comment", fallback: r.string("review", fallback: "Great service!")))
                                .font(.caption)
                                .foregroundStyle(StaffTheme.textMuted)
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
        .navigationTitle("Client Reviews")
        .task {
            let uid = auth.user?.id ?? 0
            if let res = try? await StaffAPIClient.shared.get("staff/reviews", query: ["user_id": "\(uid)"]) {
                reviews = res.dictArray("reviews").isEmpty ? res.dictArray("data") : res.dictArray("reviews")
            }
            isLoading = false
        }
    }
}

// MARK: - Team Directory with Follow, Encrypted Call & 1-Tap Direct Chat

struct StaffTeamDirectoryView: View {
    var embedded: Bool = false

    @State private var contacts: [[String: Any]] = []
    @State private var searchText = ""
    @State private var followedUserIds: Set<Int> = []
    @State private var isLoading = true
    @State private var activeConversation: StaffChatConversationItem?

    private var filteredContacts: [[String: Any]] {
        if searchText.trimmingCharacters(in: .whitespaces).isEmpty { return contacts }
        return contacts.filter {
            $0.string("name").localizedCaseInsensitiveContains(searchText) ||
            $0.string("role", fallback: $0.string("designation")).localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(StaffTheme.textMuted)
                TextField("Search salon specialists & dispatchers...", text: $searchText)
                    .font(.caption)
                    .foregroundStyle(StaffTheme.ink)
            }
            .padding(10)
            .background(StaffTheme.surface)
            .clipShape(Capsule())
            .padding(.horizontal, 16)
            .padding(.top, 8)

            if isLoading {
                Spacer()
                ProgressView().tint(StaffTheme.rose)
                Spacer()
            } else if filteredContacts.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "person.2.wave.2.fill").font(.system(size: 40)).foregroundStyle(StaffTheme.textMuted)
                    Text("No team members found").font(.subheadline).foregroundStyle(StaffTheme.ink)
                }
                Spacer()
            } else {
                List {
                    ForEach(Array(filteredContacts.enumerated()), id: \.offset) { _, person in
                        let uid = person.int("id") > 0 ? person.int("id") : person.int("user_id")
                        let name = person.string("name", fallback: "Team Member")
                        let role = person.string("role", fallback: person.string("designation", fallback: "Salon / Driver"))
                        let phone = person.string("phone", fallback: person.string("mobile"))
                        let isFollowing = followedUserIds.contains(uid) || person.bool("is_following")

                        HStack(spacing: 12) {
                            StaffAvatarView(url: person.string("avatar"), name: name, size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name).font(.subheadline.weight(.bold)).foregroundStyle(StaffTheme.ink)
                                Text(role.capitalized).font(.caption).foregroundStyle(StaffTheme.gold)
                            }
                            Spacer()
                            if uid > 0 {
                                Button {
                                    Task {
                                        if followedUserIds.contains(uid) {
                                            followedUserIds.remove(uid)
                                        } else {
                                            followedUserIds.insert(uid)
                                        }
                                        if let _ = try? await StaffAPIClient.shared.post("experts/\(uid)/follow") {
                                            return
                                        }
                                        _ = try? await StaffAPIClient.shared.post("v1/users/\(uid)/follow")
                                    }
                                } label: {
                                    Text(isFollowing ? "✓" : "+ Follow")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(isFollowing ? StaffTheme.emerald : StaffTheme.gold)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 6)
                                        .background(isFollowing ? StaffTheme.emerald.opacity(0.16) : StaffTheme.surfaceElevated)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    Task {
                                        await StaffVoipCallManager.shared.startOutgoingCall(
                                            calleeId: uid,
                                            peerName: name,
                                            peerAvatar: person.string("avatar"),
                                            isVideo: false
                                        )
                                    }
                                } label: {
                                    Image(systemName: "phone.fill")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 30, height: 30)
                                        .background(StaffTheme.emerald)
                                        .clipShape(Circle())
                                }
                                .buttonStyle(.plain)
                            }
                            Button {
                                Task {
                                    let conv = await StaffChatResolution.openDirectChat(
                                        targetUserId: uid,
                                        fallbackTitle: name,
                                        fallbackPhone: phone,
                                        role: role
                                    )
                                    activeConversation = conv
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StaffTheme.background.ignoresSafeArea())
        .modifier(StaffTeamDirectoryTitleModifier(embedded: embedded))
        .navigationDestination(item: $activeConversation) { conv in
            StaffChatThreadView(conversation: conv)
        }
        .task {
            if let res = try? await StaffAPIClient.shared.get("v1/chat/contacts") {
                contacts = res.dictArray("data").isEmpty ? res.dictArray("contacts") : res.dictArray("data")
            }
            if contacts.isEmpty, let res = try? await StaffAPIClient.shared.get("messenger/contacts") {
                contacts = res.dictArray("contacts").isEmpty ? res.dictArray("data") : res.dictArray("contacts")
            }
            isLoading = false
        }
    }
}

private struct StaffTeamDirectoryTitleModifier: ViewModifier {
    let embedded: Bool
    func body(content: Content) -> some View {
        if embedded {
            content
        } else {
            content.navigationTitle("Team Chat Directory")
        }
    }
}

// MARK: - Native 4-Tab Public Storefront Preview Sheet (`Services | Portfolio | Reels | Reviews & Info`)

struct StaffPublicProfilePreviewSheet: View {
    @Environment(StaffAuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    let coverUrl: String
    let bio: String
    var tagline: String = ""
    var cityEmirate: String = "Dubai"
    var genderScope: String = "Ladies Only"
    var minOrderAED: String = "100"
    var languages: String = "English, Arabic"
    let ratingText: String
    let reviewsCount: Int
    let galleryItems: [[String: Any]]
    var ownReels: [[String: Any]] = []

    @State private var selectedPreviewTab = "Services"
    @State private var previewServices: [[String: Any]] = []
    @State private var previewReviews: [[String: Any]] = []

    private let tabs = ["Services", "Portfolio", "Reels", "Reviews & Info"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 16:9 Cover Banner
                    if !coverUrl.isEmpty, let url = URL(string: StaffMediaURL.resolve(coverUrl)) {
                        AsyncImage(url: url) { img in
                            img.resizable().scaledToFill()
                        } placeholder: {
                            StaffTheme.surfaceElevated
                        }
                        .frame(height: 150)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                    }

                    HStack(spacing: 14) {
                        StaffAvatarView(url: auth.user?.avatar, name: auth.user?.name ?? "Pro", size: 68)
                            .overlay(Circle().stroke(StaffTheme.gold, lineWidth: 2))
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 5) {
                                Text(auth.user?.name ?? "Specialist")
                                    .font(.title3.weight(.heavy))
                                    .foregroundStyle(StaffTheme.ink)
                                Image(systemName: "checkmark.seal.fill")
                                    .foregroundStyle(StaffTheme.gold)
                            }
                            Text(auth.user?.designation ?? "Beauty Specialist")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(StaffTheme.gold)
                            Text("\(cityEmirate) • \(genderScope) • Min AED \(minOrderAED)")
                                .font(.caption2)
                                .foregroundStyle(StaffTheme.textMuted)
                            Text("\(ratingText) ★ (\(reviewsCount) Verified Reviews)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(StaffTheme.amber)
                        }
                    }

                    if !tagline.isEmpty {
                        Text(tagline)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                    }

                    // 4-Tab Switcher
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(tabs, id: \.self) { t in
                                let active = selectedPreviewTab == t
                                Button {
                                    selectedPreviewTab = t
                                } label: {
                                    Text(t)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(active ? .black : StaffTheme.ink)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(active ? StaffTheme.gold : StaffTheme.surface)
                                        .clipShape(Capsule())
                                }
                            }
                        }
                    }

                    if selectedPreviewTab == "Services" {
                        if previewServices.isEmpty {
                            Text("Your active beauty & salon services appear here with instant AED booking.")
                                .font(.caption)
                                .foregroundStyle(StaffTheme.textMuted)
                                .padding(16)
                        } else {
                            ForEach(Array(previewServices.enumerated()), id: \.offset) { _, svc in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(svc.string("name", fallback: svc.string("title", fallback: "Beauty Service")))
                                            .font(.subheadline.weight(.bold))
                                            .foregroundStyle(StaffTheme.ink)
                                        Text("\(svc.string("duration", fallback: "45")) mins")
                                            .font(.caption2)
                                            .foregroundStyle(StaffTheme.textMuted)
                                    }
                                    Spacer()
                                    Text("AED \(svc.string("price", fallback: "100"))")
                                        .font(.subheadline.weight(.heavy))
                                        .foregroundStyle(StaffTheme.gold)
                                }
                                .padding(12)
                                .background(StaffTheme.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                        }
                    } else if selectedPreviewTab == "Portfolio" {
                        mediaGridPreview(items: galleryItems, emptyText: "No portfolio photos uploaded yet.")
                    } else if selectedPreviewTab == "Reels" {
                        mediaGridPreview(items: ownReels, emptyText: "No transformation reels published yet.")
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            if !bio.isEmpty {
                                Text("About Specialist")
                                    .font(.caption.weight(.heavy))
                                    .foregroundStyle(StaffTheme.gold)
                                Text(bio)
                                    .font(.caption)
                                    .foregroundStyle(StaffTheme.ink)
                            }
                            Text("Languages: \(languages)")
                                .font(.caption)
                                .foregroundStyle(StaffTheme.textMuted)

                            ForEach(Array(previewReviews.prefix(8).enumerated()), id: \.offset) { _, r in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(r.string("customer_name", fallback: "Verified Client"))
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(StaffTheme.ink)
                                        Spacer()
                                        Text("\(r.string("rating", fallback: "5.0")) ★")
                                            .font(.caption2.weight(.heavy))
                                            .foregroundStyle(StaffTheme.amber)
                                    }
                                    Text(r.string("comment", fallback: r.string("review")))
                                        .font(.caption2)
                                        .foregroundStyle(StaffTheme.textMuted)
                                }
                                .padding(10)
                                .background(StaffTheme.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }

                    Text("Live preview of your verified Lipslay Customer App storefront.")
                        .font(.caption2)
                        .foregroundStyle(StaffTheme.emerald)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(StaffTheme.emerald.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .padding(20)
            }
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationTitle("Storefront Preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                if let sRes = try? await StaffAPIClient.shared.get("staff/services") {
                    let raw = sRes.dictArray("services").isEmpty ? sRes.dictArray("data") : sRes.dictArray("services")
                    previewServices = raw.filter { StaffBeautyCatalog.isBeautyService($0) }
                }
                let uid = auth.user?.id ?? 0
                if let rRes = try? await StaffAPIClient.shared.get("staff/reviews", query: ["user_id": "\(uid)"]) {
                    previewReviews = rRes.dictArray("reviews").isEmpty ? rRes.dictArray("data") : rRes.dictArray("reviews")
                }
            }
        }
    }

    @ViewBuilder
    private func mediaGridPreview(items: [[String: Any]], emptyText: String) -> some View {
        if items.isEmpty {
            Text(emptyText)
                .font(.caption)
                .foregroundStyle(StaffTheme.textMuted)
                .padding(16)
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    let raw = item.string("thumbnail_url", fallback: item.string("image_url", fallback: item.string("image", fallback: item.string("url"))))
                    if !raw.isEmpty, let u = URL(string: StaffMediaURL.resolve(raw)) {
                        AsyncImage(url: u) { img in
                            img.resizable().scaledToFill()
                        } placeholder: {
                            StaffTheme.surfaceElevated
                        }
                        .frame(height: 108)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    } else {
                        StaffTheme.surfaceElevated
                            .frame(height: 108)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        }
    }
}

// MARK: - 3x3 Pattern Lock Store & Interactive Setup/Verify/Clear Sheet

enum StaffPatternLockStore {
    private static let keychainKey = "staff_pattern_lock_hash"
    private static let enabledKey = "staff_pattern_lock_enabled"

    /// Reads the pattern hash from Keychain, migrating any legacy UserDefaults copy once and deleting it.
    private static func readHashMigratingIfNeeded() -> String {
        if let kc = StaffKeychainStore.read(keychainKey), !kc.isEmpty {
            if UserDefaults.standard.object(forKey: keychainKey) != nil {
                UserDefaults.standard.removeObject(forKey: keychainKey)
            }
            return kc
        }
        if let legacy = UserDefaults.standard.string(forKey: keychainKey), !legacy.isEmpty {
            // Only delete the legacy copy once the Keychain write is confirmed, so the hash is never lost.
            if StaffKeychainStore.save(keychainKey, value: legacy) {
                UserDefaults.standard.removeObject(forKey: keychainKey)
            }
            return legacy
        }
        return ""
    }

    static var isConfigured: Bool {
        let enabled = UserDefaults.standard.bool(forKey: enabledKey)
        let hash = readHashMigratingIfNeeded()
        return enabled && !hash.isEmpty
    }

    static func sha256Hex(for pattern: [Int]) -> String {
        let joined = pattern.map(String.init).joined(separator: "-")
        let digest = SHA256.hash(data: Data(joined.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    @discardableResult
    static func savePattern(_ pattern: [Int]) -> Bool {
        let hex = sha256Hex(for: pattern)
        // Enable the lock only when the hash is safely stored in the Keychain.
        guard StaffKeychainStore.save(keychainKey, value: hex) else { return false }
        UserDefaults.standard.removeObject(forKey: keychainKey)
        UserDefaults.standard.set(true, forKey: enabledKey)
        return true
    }

    static func verifyPattern(_ pattern: [Int]) -> Bool {
        let stored = readHashMigratingIfNeeded()
        guard !stored.isEmpty else { return false }
        return sha256Hex(for: pattern) == stored
    }

    static func clearPattern() {
        StaffKeychainStore.delete(keychainKey)
        UserDefaults.standard.removeObject(forKey: keychainKey)
        UserDefaults.standard.set(false, forKey: enabledKey)
    }
}

/// Reusable interactive 3x3 tactile dot grid shared by Settings setup/verify/clear and cold-start gate.
struct StaffPatternLockGridView: View {
    @Binding var currentPattern: [Int]
    @Binding var isError: Bool
    var gridSize: CGFloat = 252
    var onPatternCompleted: ([Int]) -> Void

    @State private var currentDragPoint: CGPoint? = nil

    private func nodeCenter(index: Int, in size: CGFloat) -> CGPoint {
        let col = CGFloat(index % 3)
        let row = CGFloat(index / 3)
        let step = size / 3.0
        return CGPoint(x: step * col + step / 2.0, y: step * row + step / 2.0)
    }

    var body: some View {
        ZStack {
            Canvas { context, size in
                guard !currentPattern.isEmpty else { return }
                var path = Path()
                for (idx, node) in currentPattern.enumerated() {
                    let pt = nodeCenter(index: node, in: size.width)
                    if idx == 0 {
                        path.move(to: pt)
                    } else {
                        path.addLine(to: pt)
                    }
                }
                if let dragPt = currentDragPoint {
                    path.addLine(to: dragPt)
                }
                context.stroke(
                    path,
                    with: .color(isError ? StaffPalette.danger : StaffTheme.gold),
                    style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round)
                )
            }

            ForEach(0..<9, id: \.self) { idx in
                let selected = currentPattern.contains(idx)
                let center = nodeCenter(index: idx, in: gridSize)
                ZStack {
                    Circle()
                        .fill(selected ? (isError ? StaffPalette.danger.opacity(0.25) : StaffTheme.gold.opacity(0.25)) : StaffTheme.surfaceElevated)
                        .frame(width: 48, height: 48)
                        .overlay(
                            Circle()
                                .stroke(selected ? (isError ? StaffPalette.danger : StaffTheme.gold) : StaffTheme.border, lineWidth: 2)
                        )
                    Circle()
                        .fill(selected ? (isError ? StaffPalette.danger : StaffTheme.gold) : StaffTheme.textMuted)
                        .frame(width: 14, height: 14)
                }
                .position(center)
            }
        }
        .frame(width: gridSize, height: gridSize)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    isError = false
                    currentDragPoint = value.location
                    for idx in 0..<9 {
                        let center = nodeCenter(index: idx, in: gridSize)
                        let dist = hypot(value.location.x - center.x, value.location.y - center.y)
                        if dist <= 30 && !currentPattern.contains(idx) {
                            currentPattern.append(idx)
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }
                    }
                }
                .onEnded { _ in
                    currentDragPoint = nil
                    onPatternCompleted(currentPattern)
                }
        )
    }
}

/// Full-screen cold-start 3x3 pattern gate with optional Face ID / Passcode and Sign in with password fallback.
struct StaffPatternLockGateView: View {
    let specialistName: String
    let onUnlocked: () -> Void
    let onSignOutInstead: () -> Void

    @State private var currentPattern: [Int] = []
    @State private var statusText: String = ""
    @State private var isError: Bool = false
    @State private var isEvaluatingBiometric: Bool = false
    @State private var isSigningOut: Bool = false

    var body: some View {
        ZStack {
            StaffTheme.background.ignoresSafeArea()

            VStack(spacing: 22) {
                Spacer()

                VStack(spacing: 8) {
                    Circle()
                        .fill(isError ? StaffPalette.danger.opacity(0.16) : StaffTheme.gold.opacity(0.16))
                        .frame(width: 76, height: 76)
                        .overlay(
                            Image(systemName: "square.grid.3x3.fill")
                                .font(.system(size: 34, weight: .semibold))
                                .foregroundStyle(isError ? StaffPalette.danger : StaffTheme.gold)
                        )

                    Text("Session Locked")
                        .font(.title2.weight(.heavy))
                        .foregroundStyle(StaffTheme.ink)

                    Text(
                        statusText.isEmpty
                            ? "Welcome back, \(specialistName). Draw your 3x3 security pattern to continue."
                            : statusText
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isError ? StaffPalette.danger : StaffTheme.textMuted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                }

                StaffPatternLockGridView(
                    currentPattern: $currentPattern,
                    isError: $isError,
                    onPatternCompleted: handlePatternCompleted
                )

                VStack(spacing: 12) {
                    Button {
                        authenticateWithFaceIDOrPasscode()
                    } label: {
                        HStack(spacing: 8) {
                            if isEvaluatingBiometric {
                                ProgressView().tint(.black)
                            } else {
                                Image(systemName: "faceid")
                                Text("Use Face ID / Passcode")
                                    .fontWeight(.bold)
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(.black)
                        .frame(maxWidth: 260)
                        .padding(.vertical, 13)
                        .background(StaffTheme.gold)
                        .clipShape(Capsule())
                    }
                    .disabled(isEvaluatingBiometric || isSigningOut)

                    Button {
                        guard !isSigningOut else { return }
                        isSigningOut = true
                        onSignOutInstead()
                    } label: {
                        HStack(spacing: 6) {
                            if isSigningOut {
                                ProgressView().scaleEffect(0.8)
                            }
                            Text("Sign in with password")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(StaffTheme.textMuted)
                    }
                    .disabled(isEvaluatingBiometric || isSigningOut)
                }

                Spacer()
            }
            .padding(.vertical, 24)
        }
    }

    private func handlePatternCompleted(_ pattern: [Int]) {
        guard pattern.count >= 4 else {
            isError = true
            statusText = "Connect at least 4 dots."
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            currentPattern = []
            return
        }

        if StaffPatternLockStore.verifyPattern(pattern) {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            currentPattern = []
            onUnlocked()
        } else {
            isError = true
            statusText = "Incorrect pattern. Please try again."
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            currentPattern = []
        }
    }

    private func authenticateWithFaceIDOrPasscode() {
        guard !isEvaluatingBiometric else { return }
        isEvaluatingBiometric = true
        isError = false
        statusText = ""

        let context = LAContext()
        var nsError: NSError?
        let reason = "Unlock your Lipslay Specialist & Partner session."

        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &nsError) {
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, evalError in
                Task { @MainActor in
                    isEvaluatingBiometric = false
                    if success {
                        onUnlocked()
                    } else {
                        isError = true
                        statusText = evalError?.localizedDescription ?? "Face ID / Passcode authentication cancelled."
                    }
                }
            }
        } else {
            isEvaluatingBiometric = false
            isError = true
            statusText = nsError?.localizedDescription ?? "Face ID / Passcode is not configured on this device."
        }
    }
}

enum StaffPatternLockMode: String, Identifiable {
    case setup
    case verify
    case clear
    var id: String { rawValue }
}

struct StaffPatternLockSetupSheet: View {
    @Environment(\.dismiss) private var dismiss
    let mode: StaffPatternLockMode
    var onCompleted: ((String) -> Void)? = nil

    @State private var firstPattern: [Int] = []
    @State private var currentPattern: [Int] = []
    @State private var isConfirmStep = false
    @State private var statusText: String = ""
    @State private var isError: Bool = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                VStack(spacing: 6) {
                    Image(systemName: mode == .clear ? "lock.open.fill" : "square.grid.3x3.fill")
                        .font(.system(size: 38))
                        .foregroundStyle(isError ? StaffPalette.danger : StaffTheme.gold)
                    Text(headerTitle)
                        .font(.headline.weight(.heavy))
                        .foregroundStyle(StaffTheme.ink)
                    Text(statusText.isEmpty ? defaultPrompt : statusText)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isError ? StaffPalette.danger : StaffTheme.textMuted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }

                // Interactive 3x3 Tactile Dot Grid
                StaffPatternLockGridView(
                    currentPattern: $currentPattern,
                    isError: $isError,
                    onPatternCompleted: handlePatternCompleted
                )

                if StaffPatternLockStore.isConfigured && mode != .verify {
                    Button(role: .destructive) {
                        StaffPatternLockStore.clearPattern()
                        onCompleted?("3x3 Pattern Lock cleared.")
                        dismiss()
                    } label: {
                        Text("Clear Existing Pattern Lock")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffPalette.danger)
                    }
                }

                Spacer()
            }
            .padding(.top, 28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationTitle("3x3 Pattern Lock")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private var headerTitle: String {
        switch mode {
        case .setup: return isConfirmStep ? "Confirm Your Pattern" : "Draw Security Pattern"
        case .verify: return "Verify 3x3 Pattern"
        case .clear: return "Draw Pattern to Clear"
        }
    }

    private var defaultPrompt: String {
        switch mode {
        case .setup: return isConfirmStep ? "Draw the same 3x3 pattern again to confirm." : "Connect at least 4 dots on the 3x3 grid."
        case .verify: return "Draw your saved 3x3 pattern to verify."
        case .clear: return "Draw your current pattern (or tap Clear below) to remove it."
        }
    }

    private func handlePatternCompleted(_ pattern: [Int]) {
        guard pattern.count >= 4 else {
            isError = true
            statusText = "Connect at least 4 dots."
            currentPattern = []
            return
        }

        switch mode {
        case .setup:
            if !isConfirmStep {
                firstPattern = pattern
                currentPattern = []
                isConfirmStep = true
                statusText = "Great! Draw the same pattern again to confirm."
            } else if pattern == firstPattern {
                if StaffPatternLockStore.savePattern(pattern) {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    onCompleted?("3x3 Pattern Lock saved securely.")
                    dismiss()
                } else {
                    isError = true
                    statusText = "Could not save the pattern securely. Please try again."
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                    firstPattern = []
                    currentPattern = []
                    isConfirmStep = false
                }
            } else {
                isError = true
                statusText = "Patterns did not match. Draw a new pattern."
                firstPattern = []
                currentPattern = []
                isConfirmStep = false
            }

        case .verify:
            if StaffPatternLockStore.verifyPattern(pattern) {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                onCompleted?("Pattern verified!")
                dismiss()
            } else {
                isError = true
                statusText = "Incorrect pattern. Please try again."
                currentPattern = []
            }

        case .clear:
            if StaffPatternLockStore.verifyPattern(pattern) {
                StaffPatternLockStore.clearPattern()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                onCompleted?("3x3 Pattern Lock removed.")
                dismiss()
            } else {
                isError = true
                statusText = "Incorrect pattern. Try again or tap Clear below."
                currentPattern = []
            }
        }
    }
}

// MARK: - Security, Theme, Pattern Lock, Face ID & Account Settings Sheet

struct StaffAccountSettingsSheet: View {
    @Environment(StaffAuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var themeManager = StaffThemeManager.shared

    @AppStorage("staff_push_alerts") private var pushAlerts = true
    @AppStorage("staff_sound_alerts") private var soundAlerts = true
    @AppStorage("staff_biometric_lock_enabled") private var biometricLockEnabled = false
    @AppStorage("staff_pattern_lock_enabled") private var patternLockEnabled = false
    @State private var biometricError: String?
    @State private var patternBanner: String?
    @State private var activePatternMode: StaffPatternLockMode? = nil
    @State private var showDeleteConfirm = false
    @State private var showDeleteErrorAlert = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Appearance") {
                    Picker("Theme", selection: $themeManager.mode) {
                        Text("System").tag(StaffThemeMode.system)
                        Text("Light").tag(StaffThemeMode.light)
                        Text("Dark").tag(StaffThemeMode.dark)
                    }
                    .pickerStyle(.segmented)
                }

                Section("Hardware Security & Biometrics") {
                    HStack(spacing: 10) {
                        Image(systemName: "key.shield.fill")
                            .foregroundStyle(StaffTheme.emerald)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("iOS Keychain Enclave Active")
                                .font(.subheadline.weight(.bold))
                            Text("Your session is protected with hardware Keychain encryption.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Toggle("Require Face ID / Biometric Lock", isOn: Binding(
                        get: { biometricLockEnabled },
                        set: { newValue in
                            toggleBiometricLock(newValue)
                        }
                    ))

                    if let err = biometricError {
                        Text(err)
                            .font(.caption2)
                            .foregroundStyle(.red)
                    }

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("3x3 Pattern Lock")
                                .font(.subheadline.weight(.semibold))
                            Text(patternLockEnabled && StaffPatternLockStore.isConfigured ? "Active (SHA-256 Protected)" : "Not Configured")
                                .font(.caption2)
                                .foregroundStyle(patternLockEnabled && StaffPatternLockStore.isConfigured ? StaffTheme.emerald : .secondary)
                        }
                        Spacer()
                        Button(StaffPatternLockStore.isConfigured ? "Change" : "Set Pattern") {
                            activePatternMode = .setup
                        }
                        .font(.caption.weight(.bold))
                    }

                    if StaffPatternLockStore.isConfigured {
                        HStack(spacing: 12) {
                            Button("Verify Pattern") {
                                activePatternMode = .verify
                            }
                            .font(.caption.weight(.semibold))
                            Spacer()
                            Button("Clear Pattern", role: .destructive) {
                                activePatternMode = .clear
                            }
                            .font(.caption.weight(.semibold))
                        }
                    }

                    if let pMsg = patternBanner {
                        Text(pMsg)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(StaffTheme.emerald)
                    }
                }

                Section("Dispatch Notifications") {
                    Toggle("Booking Dispatch Push & VoIP Alerts", isOn: $pushAlerts)
                    Toggle("Sound & Haptic Alerts", isOn: $soundAlerts)
                }

                Section("Support & Legal") {
                    Link("Lipslay Privacy Policy", destination: URL(string: "https://lipslay.ae/privacy-policy")!)
                    Link("Terms of Service", destination: URL(string: "https://lipslay.ae/terms")!)
                }

                Section("Account & Data") {
                    Button(role: .destructive) {
                        showDeleteConfirm = true
                    } label: {
                        HStack {
                            Image(systemName: "trash.fill")
                            Text("Delete Account")
                                .fontWeight(.semibold)
                        }
                    }
                }
            }
            .navigationTitle("Security & Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $activePatternMode) { mode in
                StaffPatternLockSetupSheet(mode: mode) { msg in
                    patternBanner = msg
                    patternLockEnabled = StaffPatternLockStore.isConfigured
                }
            }
            .alert("Delete Account Permanently?", isPresented: $showDeleteConfirm) {
                Button("Cancel", role: .cancel) {}
                Button("Delete Account", role: .destructive) {
                    Task {
                        let ok = await auth.deleteAccount()
                        if ok {
                            StaffLocationTracker.shared.stopAllTracking()
                            dismiss()
                        } else {
                            showDeleteErrorAlert = true
                        }
                    }
                }
            } message: {
                Text("This permanently deletes your Lipslay Staff & Partner account and associated storefront data.")
            }
            .alert("Account Deletion Failed", isPresented: $showDeleteErrorAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(auth.deleteAccountError ?? "Unable to delete account right now. Please check your internet connection and try again.")
            }
        }
        .preferredColorScheme(themeManager.mode.colorScheme)
    }

    private func toggleBiometricLock(_ enable: Bool) {
        biometricError = nil
        guard enable else {
            biometricLockEnabled = false
            return
        }
        let context = LAContext()
        var authError: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) {
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Verify Face ID / Passcode to enable App Lock") { success, _ in
                Task { @MainActor in
                    if success {
                        biometricLockEnabled = true
                    } else {
                        biometricLockEnabled = false
                        biometricError = "Verification cancelled."
                    }
                }
            }
        } else {
            biometricLockEnabled = false
            biometricError = authError?.localizedDescription ?? "Face ID / Passcode is not configured on this iPhone."
        }
    }
}
