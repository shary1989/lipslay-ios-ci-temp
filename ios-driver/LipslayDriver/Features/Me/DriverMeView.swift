import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit
import Charts

private func driverDownscaleJpegData(
    _ data: Data,
    maxDimension: CGFloat = 1280,
    compressionQuality: CGFloat = 0.82
) -> Data {
    guard let image = UIImage(data: data) else { return data }
    let size = image.size
    let maxSide = max(size.width, size.height)
    guard maxSide > maxDimension, maxSide > 0 else {
        return image.jpegData(compressionQuality: compressionQuality) ?? data
    }
    let scale = maxDimension / maxSide
    let targetSize = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1.0
    let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
    let resized = renderer.image { _ in
        image.draw(in: CGRect(origin: .zero, size: targetSize))
    }
    return resized.jpegData(compressionQuality: compressionQuality) ?? (image.jpegData(compressionQuality: compressionQuality) ?? data)
}

struct DriverMeView: View {
    var selectedRootTab: Binding<Int> = .constant(4)

    @EnvironmentObject private var session: DriverSessionStore
    @EnvironmentObject private var theme: DriverThemeManager
    @EnvironmentObject private var locationTracker: DriverLocationTracker

    @State private var showNotificationsSheet = false
    @State private var showQrSheet = false
    @State private var showAvatarDialog = false
    @State private var showAvatarCamera = false
    @State private var showAvatarLibraryPicker = false
    @State private var selectedAvatarItem: PhotosPickerItem?
    @State private var isUploadingAvatar = false
    @State private var avatarFeedback: String?
    @State private var copiedAffiliate = false
    @State private var activeTopUpPurpose: DriverCheckoutPurpose?
    @State private var showLogoutConfirmation = false

    private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)

    private var effectiveAffiliateCode: String {
        if !session.affiliateCode.isEmpty { return session.affiliateCode }
        return session.userId > 0 ? "DRIVER-\(session.userId)" : "DRIVER-UAE"
    }

    private var effectiveAffiliateLink: String {
        if !session.affiliateLink.isEmpty { return session.affiliateLink }
        return "\(DriverConfig.webOrigin)/r/\(effectiveAffiliateCode)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    // =========================================================================
                    // 1. TOP IDENTITY CARD (Tappable Avatar + Duty Toggle + Wallet + Affiliate QR)
                    // =========================================================================
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 14) {
                            Button {
                                showAvatarDialog = true
                            } label: {
                                ZStack(alignment: .bottomTrailing) {
                                    DriverAvatarView(
                                        url: session.avatarUrl,
                                        name: session.name.isEmpty ? "Driver" : session.name,
                                        size: 66
                                    )
                                    .overlay(
                                        Circle()
                                            .stroke(DriverPalette.gold, lineWidth: 2)
                                    )

                                    ZStack {
                                        Circle()
                                            .fill(DriverPalette.coral)
                                            .frame(width: 24, height: 24)
                                        if isUploadingAvatar {
                                            ProgressView()
                                                .scaleEffect(0.6)
                                                .tint(.white)
                                        } else {
                                            Image(systemName: "camera.fill")
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                                    .offset(x: 2, y: 2)
                                }
                            }
                            .buttonStyle(.plain)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(session.name.isEmpty ? "UAE Fleet Captain" : session.name)
                                    .font(.title3.bold())
                                    .lineLimit(1)

                                Text(session.userId > 0 ? "Driver ID #\(session.userId) · \(session.approvalStatus)" : "UAE Fleet Partner · \(session.approvalStatus)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)

                                // Wallet Chip + Quick Top-Up
                                HStack(spacing: 6) {
                                    NavigationLink {
                                        DriverEarningsView()
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "creditcard.fill")
                                                .font(.caption2)
                                            Text(DriverMoney.format(session.walletBalance))
                                                .font(.caption.bold())
                                        }
                                        .foregroundStyle(DriverPalette.emerald)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(DriverPalette.emerald.opacity(0.12))
                                        .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        activeTopUpPurpose = .walletTopUp(amount: 100.0)
                                    } label: {
                                        Text("+ Top Up")
                                            .font(.caption2.bold())
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 4)
                                            .background(DriverPalette.navBlue)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            Spacer(minLength: 0)
                        }

                        if let avatarFeedback {
                            Text(avatarFeedback)
                                .font(.caption2.bold())
                                .foregroundStyle(avatarFeedback.lowercased().contains("updated") ? DriverPalette.emerald : DriverPalette.coral)
                        }

                        Divider()

                        // Duty Switch Row inside Identity Card
                        HStack {
                            Circle()
                                .fill(session.dutyOn ? DriverPalette.emerald : Color.secondary.opacity(0.45))
                                .frame(width: 9, height: 9)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(session.dutyOn ? "On Duty · Live Dispatch Active" : "Off Duty · Dispatch Paused")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(session.dutyOn ? DriverPalette.emerald : .primary)
                                Text("\(session.coveredEmirates) · \(Int(session.radiusKm)) km radar")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { session.dutyOn },
                                set: { want in toggleDuty(want) }
                            ))
                            .labelsHidden()
                            .tint(DriverPalette.emerald)
                        }

                        // Compact Partner Affiliate Strip (QR + Copy + Share)
                        HStack(spacing: 8) {
                            Image(systemName: "qrcode.viewfinder")
                                .foregroundStyle(DriverPalette.gold)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Partner Code: \(effectiveAffiliateCode)")
                                    .font(.caption.bold())
                                Text("Earn instant wallet rewards on referrals")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                showQrSheet = true
                            } label: {
                                Image(systemName: "qrcode")
                                    .font(.caption.bold())
                                    .foregroundStyle(.primary)
                                    .frame(width: 30, height: 30)
                                    .background(Color(.tertiarySystemGroupedBackground))
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                UIPasteboard.general.string = effectiveAffiliateLink
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                copiedAffiliate = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                                    copiedAffiliate = false
                                }
                            } label: {
                                Text(copiedAffiliate ? "Copied" : "Copy")
                                    .font(.caption2.bold())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(copiedAffiliate ? DriverPalette.emerald : DriverPalette.navBlue)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)

                            ShareLink(item: effectiveAffiliateLink) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.caption.bold())
                                    .foregroundStyle(.primary)
                                    .frame(width: 30, height: 30)
                                    .background(Color(.tertiarySystemGroupedBackground))
                                    .clipShape(Circle())
                            }
                        }
                        .padding(10)
                        .background(Color(.tertiarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .padding(16)
                    .background(DriverTheme.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(DriverTheme.border, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                    // =========================================================================
                    // 2. 4-COLUMN 12-TILE FLEET HUB GRID (`LOCK-171` Parity)
                    // =========================================================================
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Fleet Command Hub")
                            .font(.subheadline.bold())
                            .padding(.horizontal, 4)

                        LazyVGrid(columns: gridColumns, spacing: 10) {
                            // 1. Edit Profile
                            NavigationLink {
                                DriverEditProfileView()
                            } label: {
                                DriverHubTileLabel(icon: "person.text.rectangle.fill", title: "Edit Profile", tint: DriverPalette.navBlue)
                            }
                            .buttonStyle(.plain)

                            // 2. Shift Summary (Earnings, Top-Up & 2x Bonus)
                            NavigationLink {
                                DriverEarningsView()
                            } label: {
                                DriverHubTileLabel(icon: "chart.bar.doc.horizontal.fill", title: "Shift Summary", tint: DriverPalette.emerald)
                            }
                            .buttonStyle(.plain)

                            // 3. Withdraw
                            NavigationLink {
                                DriverWithdrawView()
                            } label: {
                                DriverHubTileLabel(icon: "banknote.fill", title: "Withdraw", tint: DriverPalette.gold)
                            }
                            .buttonStyle(.plain)

                            // 4. Availability
                            NavigationLink {
                                DriverSlotsView()
                            } label: {
                                DriverHubTileLabel(icon: "calendar.badge.clock", title: "Availability", tint: DriverPalette.coral)
                            }
                            .buttonStyle(.plain)

                            // 5. Vehicle & Docs
                            NavigationLink {
                                DriverVehicleComplianceView()
                            } label: {
                                DriverHubTileLabel(icon: "car.fill", title: "Vehicle & Docs", tint: DriverPalette.navBlue)
                            }
                            .buttonStyle(.plain)

                            // 6. Zones & Radar
                            NavigationLink {
                                DriverZonesAndRadarView()
                            } label: {
                                DriverHubTileLabel(icon: "dot.radiowaves.left.and.right", title: "Zones & Radar", tint: DriverPalette.emerald)
                            }
                            .buttonStyle(.plain)

                            // 7. Past Trips (Jumps to Jobs Tab -> Dropped Sub-Tab -> All Past Trips)
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                session.requestedPastTripsAllHistory = true
                                session.requestedJobsSubTab = 1
                                selectedRootTab.wrappedValue = 0
                            } label: {
                                DriverHubTileLabel(icon: "clock.arrow.circlepath", title: "Past Trips", tint: DriverPalette.amber)
                            }
                            .buttonStyle(.plain)

                            // 8. Affiliate Hub (Power Pass 200% + Quests)
                            NavigationLink {
                                DriverPowerPassAndAffiliateView()
                            } label: {
                                DriverHubTileLabel(icon: "gift.fill", title: "Affiliate Hub", tint: DriverPalette.rose)
                            }
                            .buttonStyle(.plain)

                            // 9. Team Chat (Jumps to Chat Tab)
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                selectedRootTab.wrappedValue = 2
                            } label: {
                                DriverHubTileLabel(
                                    icon: "bubble.left.and.bubble.right.fill",
                                    title: "Team Chat",
                                    tint: DriverPalette.navBlue,
                                    badgeCount: session.unreadChatsCount
                                )
                            }
                            .buttonStyle(.plain)

                            // 10. KYC Docs (4 Emirates Compliance Cards)
                            NavigationLink {
                                DriverKycComplianceView()
                            } label: {
                                DriverHubTileLabel(icon: "checkmark.shield.fill", title: "KYC Docs", tint: DriverPalette.emerald)
                            }
                            .buttonStyle(.plain)

                            // 11. Appearance & Biometrics
                            NavigationLink {
                                DriverAppearanceSettingsView()
                            } label: {
                                DriverHubTileLabel(icon: "paintbrush.pointed.fill", title: "Appearance", tint: DriverPalette.amber)
                            }
                            .buttonStyle(.plain)

                            // 12. Safety & SOS
                            NavigationLink {
                                DriverSafetyAndSosView()
                            } label: {
                                DriverHubTileLabel(icon: "sos.circle.fill", title: "Safety & SOS", tint: DriverPalette.danger)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    // =========================================================================
                    // 3. QUICK FLEET SHORTCUT ROWS + SIGN OUT
                    // =========================================================================
                    VStack(spacing: 0) {
                        NavigationLink {
                            DriverTimeOffView()
                        } label: {
                            DriverMeMenuRow(
                                icon: "sun.max.fill",
                                tint: DriverPalette.amber,
                                title: "Time Off & Holidays",
                                subtitle: "Request single day off or multi-day leave"
                            )
                        }
                        Divider().padding(.leading, 50)

                        NavigationLink {
                            DriverPowerPassAndAffiliateView()
                        } label: {
                            DriverMeMenuRow(
                                icon: "flame.fill",
                                tint: DriverPalette.rose,
                                title: "Power Pass & Partner Quests",
                                subtitle: "200% pool cap, auto-compound & 4-tier Influencer quests"
                            )
                        }
                    }
                    .background(DriverTheme.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(DriverTheme.border, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                    DriverPrimaryButton(
                        title: "Sign Out",
                        icon: "rectangle.portrait.and.arrow.right",
                        useNavy: true
                    ) {
                        showLogoutConfirmation = true
                    }
                    .padding(.top, 4)
                    .confirmationDialog(
                        "Sign Out of Lipslay Driver Partner?",
                        isPresented: $showLogoutConfirmation,
                        titleVisibility: .visible
                    ) {
                        Button("Sign Out", role: .destructive) {
                            performLogout()
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("You will stop receiving live dispatch assignments until you sign back in.")
                    }

                    Text("Lipslay Driver Partner v\(DriverConfig.appVersion) · UAE Fleet")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 8)
                }
                .padding(16)
            }
            .background(DriverTheme.background)
            .navigationTitle("Driver Profile")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showNotificationsSheet = true
                    } label: {
                        Image(systemName: "bell.fill")
                    }
                }
            }
            .confirmationDialog("Update Driver Profile Photo", isPresented: $showAvatarDialog, titleVisibility: .visible) {
                Button("Capture via 0.5x–3x Camera Studio") {
                    showAvatarCamera = true
                }
                Button("Choose from Photo Library") {
                    showAvatarLibraryPicker = true
                }
                Button("Cancel", role: .cancel) {}
            }
            .photosPicker(isPresented: $showAvatarLibraryPicker, selection: $selectedAvatarItem, matching: .images)
            .onChange(of: selectedAvatarItem) { _, item in
                guard let item else { return }
                Task {
                    let data = try? await item.loadTransferable(type: Data.self)
                    await MainActor.run {
                        self.selectedAvatarItem = nil
                    }
                    if let data {
                        await uploadAvatarWithFallbacks(imageData: data)
                    }
                }
            }
            .fullScreenCover(isPresented: $showAvatarCamera) {
                DriverCameraStudioSheet(
                    title: "Driver Profile Photo",
                    mode: .photoOnly
                ) { media in
                    if case .photo(let data) = media {
                        Task {
                            await uploadAvatarWithFallbacks(imageData: data)
                        }
                    }
                }
            }
            .sheet(isPresented: $showNotificationsSheet) {
                DriverNotificationsSheetView()
                    .environmentObject(DriverSessionStore.shared)
                    .environment(DriverAuthStore.shared)
            }
            .sheet(isPresented: $showQrSheet) {
                DriverQRCodeSheet(code: effectiveAffiliateCode, shareLink: effectiveAffiliateLink)
            }
            .sheet(item: $activeTopUpPurpose) { purpose in
                DriverUniversalCheckoutSheet(purpose: purpose) {
                    refreshBootstrap()
                }
                .environmentObject(DriverSessionStore.shared)
                .environment(DriverAuthStore.shared)
            }
            .onAppear {
                refreshBootstrap()
            }
        }
    }

    private func toggleDuty(_ want: Bool) {
        let previousDuty = session.dutyOn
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
                }
            }
        }
    }

    private func refreshBootstrap() {
        Task {
            if let boot = try? await DriverApiClient.shared.get("/driver/bootstrap") {
                await MainActor.run {
                    session.applyBootstrap(boot, refreshDuty: false)
                }
            }
            if let walletRes = try? await DriverApiClient.shared.get("/account/wallet") {
                let d = walletRes.object("data") ?? walletRes
                let bal = d.double("balance", fallback: walletRes.double("wallet_balance", fallback: session.walletBalance))
                await MainActor.run {
                    session.setWalletBalance(bal)
                }
            }
        }
    }

    /// Resilient avatar upload chain: `/account/avatar` -> `/driver/avatar` -> `/discover/profile`
    private func uploadAvatarWithFallbacks(imageData: Data) async {
        await MainActor.run {
            self.isUploadingAvatar = true
            self.avatarFeedback = nil
        }

        let compressed: Data = driverDownscaleJpegData(imageData, maxDimension: 1280, compressionQuality: 0.82)

        let endpoints = [
            "/account/avatar",
            "/driver/avatar",
            "/discover/profile"
        ]

        var extractedUrl = ""
        var uploadSucceeded = false

        for ep in endpoints {
            if let res = try? await DriverAPIClient.shared.uploadMultipart(
                ep,
                fields: ["name": session.name],
                fileField: "avatar",
                fileName: "driver_avatar_\(Int(Date().timeIntervalSince1970)).jpg",
                mimeType: "image/jpeg",
                fileData: compressed
            ) {
                let noErrors = res["errors"] == nil && res["error"] == nil && (res["status"] as? Bool != false)
                guard noErrors else { continue }
                let dataDict = res.dict("data") ?? res.dict("user") ?? res
                let candidate = dataDict.string(
                    "avatar_url",
                    fallback: dataDict.string(
                        "avatar",
                        fallback: res.string("avatar_url", fallback: res.string("url"))
                    )
                )
                if !candidate.isEmpty {
                    extractedUrl = candidate
                    uploadSucceeded = true
                    break
                }
                if res.bool("success") || res.string("status").lowercased() == "ok" || (res["status"] as? Bool) == true {
                    uploadSucceeded = true
                    break
                }
            }
        }

        await MainActor.run {
            self.isUploadingAvatar = false
            if !extractedUrl.isEmpty {
                session.avatarUrl = extractedUrl
                UserDefaults.standard.set(extractedUrl, forKey: "driver_avatar")
                session.persistProfileFields()
                self.avatarFeedback = "Profile photo updated!"
            } else if uploadSucceeded {
                self.avatarFeedback = "Profile photo updated!"
                refreshBootstrap()
            } else {
                self.avatarFeedback = "Could not upload photo right now. Please retry."
            }
        }
    }

    private func performLogout() {
        Task {
            await session.unbindPushTokensBeforeLogout()
            _ = try? await DriverApiClient.shared.post("/v1/presence/heartbeat", body: [
                "status": "offline",
                "is_foreground": false
            ])
            if (try? await DriverApiClient.shared.post("/driver/logout")) == nil {
                _ = try? await DriverApiClient.shared.post("/logout")
            }
            await MainActor.run {
                DriverQueueRealtime.shared.disconnect()
                DriverVoipCallManager.shared.stopWatchingAndEndAll()
                DriverIncomingCallWatcher.shared.stopWatching()
                session.clear()
            }
        }
    }
}

// MARK: - Hub Grid Tile & Menu Row Components
private struct DriverHubTileLabel: View {
    let icon: String
    let title: String
    let tint: Color
    var badgeCount: Int = 0

    var body: some View {
        VStack(spacing: 7) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(tint.opacity(0.14))
                    .frame(width: 44, height: 44)
                    .overlay(
                        Image(systemName: icon)
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(tint)
                    )

                if badgeCount > 0 {
                    Text(badgeCount > 99 ? "99+" : "\(badgeCount)")
                        .font(.system(size: 9, weight: .heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(DriverPalette.danger)
                        .clipShape(Capsule())
                        .offset(x: 6, y: -4)
                }
            }

            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .padding(.horizontal, 4)
        .background(DriverTheme.surface)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(DriverTheme.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct DriverMeMenuRow: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9)
                    .fill(tint.opacity(0.14))
                    .frame(width: 34, height: 34)
                Image(systemName: icon)
                    .font(.subheadline.bold())
                    .foregroundStyle(tint)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.bold())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}

private struct DriverMeStatTile: View {
    let label: String
    let value: String
    let tint: Color

    var body: some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.headline.bold())
                .foregroundStyle(tint)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(tint.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Tile 1: Edit Driver Profile (`POST /updateUser`)
struct DriverEditProfileView: View {
    @EnvironmentObject private var session: DriverSessionStore
    @State private var name: String = ""
    @State private var username: String = ""
    @State private var phone: String = ""
    @State private var whatsapp: String = ""
    @State private var email: String = ""
    @State private var bio: String = ""
    @State private var isSaving = false
    @State private var feedbackMessage: String?
    @State private var showDeleteAccountAlert = false
    @State private var isDeletingAccount = false

    var body: some View {
        Form {
            Section("Identity & Handle") {
                TextField("Full Name", text: $name)
                TextField("Username / Handle", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            Section("Contact Channels") {
                TextField("Mobile Number (+971...)", text: $phone)
                    .keyboardType(.phonePad)
                TextField("WhatsApp Number (+971...)", text: $whatsapp)
                    .keyboardType(.phonePad)
                TextField("Email Address", text: $email)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            Section("Driver Bio & Notes") {
                TextField("Short bio (languages spoken, UAE fleet experience)", text: $bio, axis: .vertical)
                    .lineLimit(3...5)
            }

            if let feedbackMessage {
                Section {
                    Text(feedbackMessage)
                        .font(.caption.bold())
                        .foregroundStyle(feedbackMessage.lowercased().contains("saved") ? DriverPalette.emerald : DriverPalette.coral)
                }
            }

            Section {
                DriverPrimaryButton(
                    title: "Save Profile",
                    icon: "checkmark.circle.fill",
                    isLoading: isSaving,
                    disabled: name.trimmingCharacters(in: .whitespaces).isEmpty,
                    useNavy: true
                ) {
                    saveProfile()
                }
            }

            Section {
                Button(role: .destructive) {
                    showDeleteAccountAlert = true
                } label: {
                    HStack {
                        Spacer()
                        if isDeletingAccount {
                            ProgressView()
                                .padding(.trailing, 6)
                        }
                        Label("Delete Account", systemImage: "trash.fill")
                            .font(.subheadline.bold())
                        Spacer()
                    }
                }
                .disabled(isDeletingAccount)
            } header: {
                Text("Account & Privacy")
            } footer: {
                Text("Permanently deletes your Lipslay Driver account, clears cached dispatch data, and signs you out immediately.")
            }
        }
        .navigationTitle("Edit Profile")
        .alert("Delete Driver Account?", isPresented: $showDeleteAccountAlert) {
            Button("Delete Account & Sign Out", role: .destructive) {
                isDeletingAccount = true
                feedbackMessage = nil
                Task {
                    await MainActor.run {
                        DriverQueueRealtime.shared.disconnect()
                        DriverIncomingCallWatcher.shared.stopWatching()
                    }
                    do {
                        try await session.deleteAccountAndSignOut()
                    } catch {
                        await MainActor.run {
                            isDeletingAccount = false
                            feedbackMessage = error.localizedDescription
                        }
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Are you sure you want to delete your Lipslay Driver account? Cached bookings and session credentials will be permanently removed.")
        }
        .onAppear {
            name = session.name
            username = session.username
            phone = session.phone
            whatsapp = session.whatsapp.isEmpty ? session.phone : session.whatsapp
            email = session.email
            bio = session.bio
        }
    }

    private func saveProfile() {
        isSaving = true
        feedbackMessage = nil
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPhone = DriverPhoneNormalizer.normalize(phone)
        let cleanWa = DriverPhoneNormalizer.normalize(whatsapp)
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBio = bio.trimmingCharacters(in: .whitespacesAndNewlines)

        Task {
            let payload: [String: Any] = [
                "user_id": session.userId,
                "name": cleanName,
                "username": cleanUser,
                "phone": cleanPhone,
                "whatsapp": cleanWa,
                "email": cleanEmail,
                "bio": cleanBio
            ]
            do {
                let res = try await DriverApiClient.shared.post("/updateUser", body: payload)
                let okFlag = (res.raw["status"] as? Bool != false) && (res.raw["ok"] as? Bool != false) && res.raw["errors"] == nil && res.raw["error"] == nil
                guard okFlag else {
                    throw DriverApiError.message(res.string("message", fallback: res.string("error", fallback: "Could not save profile.")), 422)
                }
                await MainActor.run {
                    session.name = cleanName
                    session.username = cleanUser
                    session.phone = cleanPhone
                    session.whatsapp = cleanWa
                    session.email = cleanEmail
                    session.bio = cleanBio
                    UserDefaults.standard.set(cleanName, forKey: "driver_name")
                    UserDefaults.standard.set(cleanPhone, forKey: "driver_phone")
                    UserDefaults.standard.set(cleanEmail, forKey: "driver_email")
                    session.persistProfileFields()
                    self.isSaving = false
                    self.feedbackMessage = "Profile saved!"
                }
            } catch {
                await MainActor.run {
                    self.isSaving = false
                    self.feedbackMessage = error.localizedDescription
                }
            }
        }
    }
}

// MARK: - Tile 5: Vehicle & Fleet Specs (`POST /updateUser`)
struct DriverVehicleComplianceView: View {
    @EnvironmentObject private var session: DriverSessionStore
    @State private var vehicleInfo: String = ""
    @State private var plateNumber: String = ""
    @State private var vehicleColor: String = ""
    @State private var seatCapacity: Int = 4
    @State private var isSaving = false
    @State private var feedback: String?
    @State private var feedbackIsError = false

    var body: some View {
        Form {
            Section("Assigned Fleet Vehicle") {
                TextField("e.g. Fleet Sedan • Plate Code & Number", text: $vehicleInfo)
                TextField("UAE Plate Number (e.g. DXB A 48291)", text: $plateNumber)
                    .textInputAutocapitalization(.characters)
                TextField("Exterior Color (e.g. Pearl White)", text: $vehicleColor)
                Stepper("Passenger Seat Capacity: \(seatCapacity)", value: $seatCapacity, in: 1...14)
            }

            Section("Compliance Status") {
                LabeledContent("Fleet Approval", value: session.approvalStatus)
                LabeledContent("RTA / Commercial Insurance", value: "Verified")
            }

            if let feedback {
                Section {
                    Text(feedback)
                        .font(.caption.bold())
                        .foregroundStyle(feedbackIsError ? DriverPalette.danger : DriverPalette.emerald)
                }
            }

            Section {
                DriverPrimaryButton(title: "Save Vehicle Details", icon: "car.fill", isLoading: isSaving, useNavy: true) {
                    saveVehicle()
                }
            }
        }
        .navigationTitle("Vehicle & Docs")
        .onAppear {
            vehicleInfo = session.vehicleInfo
            plateNumber = session.plateNumber
            vehicleColor = session.vehicleColor
            seatCapacity = max(1, session.seatCapacity)
        }
    }

    private func saveVehicle() {
        isSaving = true
        feedback = nil
        feedbackIsError = false
        let vInfo = vehicleInfo.trimmingCharacters(in: .whitespacesAndNewlines)
        let plate = plateNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        let color = vehicleColor.trimmingCharacters(in: .whitespacesAndNewlines)
        let seats = seatCapacity

        Task {
            do {
                let res = try await DriverApiClient.shared.post("/updateUser", body: [
                    "user_id": session.userId,
                    "vehicle_info": vInfo,
                    "plate_number": plate,
                    "vehicle_color": color,
                    "seat_capacity": seats
                ])
                let okFlag = (res.raw["status"] as? Bool != false) && (res.raw["ok"] as? Bool != false) && res.raw["errors"] == nil && res.raw["error"] == nil
                guard okFlag else {
                    throw DriverApiError.message(res.string("message", fallback: res.string("error", fallback: "Could not save vehicle details.")), 422)
                }
                await MainActor.run {
                    if !vInfo.isEmpty { session.vehicleInfo = vInfo }
                    session.plateNumber = plate
                    session.vehicleColor = color
                    session.seatCapacity = seats
                    session.persistProfileFields()
                    self.isSaving = false
                    self.feedbackIsError = false
                    self.feedback = "Vehicle specifications saved!"
                }
            } catch {
                await MainActor.run {
                    self.isSaving = false
                    self.feedbackIsError = true
                    self.feedback = error.localizedDescription
                }
            }
        }
    }
}

// MARK: - Tile 6: UAE Emirates Zones & Dispatch Radar (`POST /updateUser`)
struct DriverZonesAndRadarView: View {
    @EnvironmentObject private var session: DriverSessionStore
    @State private var selectedEmirates: Set<String> = ["Dubai", "Sharjah", "Ajman"]
    @State private var radiusKm: Double = 25.0
    @State private var isSaving = false
    @State private var feedback: String?
    @State private var feedbackIsError = false

    private let allEmirates = [
        "Dubai",
        "Abu Dhabi",
        "Sharjah",
        "Ajman",
        "Ras Al Khaimah",
        "Fujairah",
        "Umm Al Quwain"
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Covered UAE Emirates", systemImage: "map.fill")
                        .font(.headline.bold())
                    Text("Select the Emirates where you accept specialist pickup & home salon client trips.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(allEmirates, id: \.self) { emirate in
                            let isSelected = selectedEmirates.contains(emirate)
                            Button {
                                if isSelected && selectedEmirates.count > 1 {
                                    selectedEmirates.remove(emirate)
                                } else {
                                    selectedEmirates.insert(emirate)
                                }
                            } label: {
                                HStack {
                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(isSelected ? .white : .secondary)
                                    Text(emirate)
                                        .font(.caption.bold())
                                        .foregroundStyle(isSelected ? .white : .primary)
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 11)
                                .background(isSelected ? DriverPalette.navBlue : Color(.tertiarySystemGroupedBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 16))

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Dispatch Radar Radius", systemImage: "dot.radiowaves.left.and.right")
                            .font(.headline.bold())
                        Spacer()
                        Text("\(Int(radiusKm)) km")
                            .font(.title3.bold())
                            .foregroundStyle(DriverPalette.coral)
                    }

                    Slider(value: $radiusKm, in: 3...65, step: 1)
                        .tint(DriverPalette.coral)

                    HStack {
                        Text("3 km (Hyper-local)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("65 km (Inter-Emirate)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 16))

                if let feedback {
                    Text(feedback)
                        .font(.caption.bold())
                        .foregroundStyle(feedbackIsError ? DriverPalette.danger : DriverPalette.emerald)
                }

                DriverPrimaryButton(title: "Save Zones & Radar", icon: "checkmark.seal.fill", isLoading: isSaving, useNavy: true) {
                    saveZones()
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Zones & Radar")
        .onAppear {
            let parsed = session.coveredEmirates
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !parsed.isEmpty {
                selectedEmirates = Set(parsed)
            }
            radiusKm = Double(min(65, max(3, session.radiusKm)))
        }
    }

    private func saveZones() {
        isSaving = true
        feedback = nil
        feedbackIsError = false
        let ordered = allEmirates.filter { selectedEmirates.contains($0) }
        let csv = ordered.joined(separator: ", ")

        Task {
            do {
                let res = try await DriverApiClient.shared.post("/updateUser", body: [
                    "user_id": session.userId,
                    "covered_emirates": csv,
                    "emirates": ordered,
                    "radius_km": Int(radiusKm)
                ])
                let okFlag = (res.raw["status"] as? Bool != false) && (res.raw["ok"] as? Bool != false) && res.raw["errors"] == nil && res.raw["error"] == nil
                guard okFlag else {
                    throw DriverApiError.message(res.string("message", fallback: res.string("error", fallback: "Could not save zones & radar.")), 422)
                }
                await MainActor.run {
                    session.coveredEmirates = csv
                    session.radiusKm = Int(radiusKm)
                    session.persistProfileFields()
                    self.isSaving = false
                    self.feedbackIsError = false
                    self.feedback = "Zones & \(Int(radiusKm)) km dispatch radar saved!"
                }
            } catch {
                await MainActor.run {
                    self.isSaving = false
                    self.feedbackIsError = true
                    self.feedback = error.localizedDescription
                }
            }
        }
    }
}

// MARK: - Tile 10: UAE Driver KYC Compliance Documents (`POST /driver/kyc` + `0.5x–3x` Camera Studio)
private struct DriverKycDocSpec: Identifiable {
    let id: String // emirates_id, license, mulkiya, police_clearance
    let title: String
    let subtitle: String
    let icon: String
}

struct DriverKycComplianceView: View {
    @EnvironmentObject private var session: DriverSessionStore
    @State private var activeCameraDoc: DriverKycDocSpec?
    @State private var activePickerDocKey: String?
    @State private var showLibraryPicker = false
    @State private var showPdfImporter = false
    @State private var selectedItem: PhotosPickerItem?
    @State private var uploadingDocKey: String?
    @State private var statusBanner: String?
    @State private var errorBanner: String?

    private let docs: [DriverKycDocSpec] = [
        DriverKycDocSpec(id: "emirates_id", title: "UAE Emirates ID", subtitle: "Front or back of valid resident Emirates ID (Photo or PDF)", icon: "person.text.rectangle.fill"),
        DriverKycDocSpec(id: "license", title: "UAE Driving License", subtitle: "Valid RTA / UAE light vehicle driving license (Photo or PDF)", icon: "creditcard.and.123"),
        DriverKycDocSpec(id: "mulkiya", title: "Vehicle Mulkiya", subtitle: "Commercial / private vehicle registration card (Photo or PDF)", icon: "car.badge.gearshape.fill"),
        DriverKycDocSpec(id: "police_clearance", title: "Police Clearance", subtitle: "UAE Good Conduct certificate (Photo or PDF)", icon: "checkmark.shield.fill")
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let statusBanner {
                    HStack {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(DriverPalette.emerald)
                        Text(statusBanner)
                            .font(.caption.bold())
                        Spacer()
                    }
                    .padding(12)
                    .background(DriverPalette.emerald.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                if let errorBanner {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(DriverPalette.danger)
                        Text(errorBanner)
                            .font(.caption.bold())
                            .foregroundStyle(DriverPalette.danger)
                        Spacer()
                    }
                    .padding(12)
                    .background(DriverPalette.danger.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                ForEach(docs) { doc in
                    let badge = kycBadge(for: doc.id)
                    let isUploading = (uploadingDocKey == doc.id)

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: doc.icon)
                                .font(.title3)
                                .foregroundStyle(DriverPalette.navBlue)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(doc.title)
                                    .font(.subheadline.bold())
                                Text(doc.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(badge.label)
                                .font(.caption2.bold())
                                .foregroundStyle(badge.color)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(badge.color.opacity(0.14))
                                .clipShape(Capsule())
                        }

                        HStack(spacing: 8) {
                            DriverSecondaryButton(
                                title: isUploading ? "Uploading…" : "Camera",
                                icon: "camera.aperture",
                                tint: DriverPalette.coral
                            ) {
                                guard !isUploading else { return }
                                activeCameraDoc = doc
                            }

                            DriverSecondaryButton(
                                title: "Library",
                                icon: "photo.on.rectangle",
                                tint: DriverPalette.navBlue
                            ) {
                                guard !isUploading else { return }
                                activePickerDocKey = doc.id
                                showLibraryPicker = true
                            }

                            DriverSecondaryButton(
                                title: "PDF / File",
                                icon: "doc.fill",
                                tint: DriverPalette.emerald
                            ) {
                                guard !isUploading else { return }
                                activePickerDocKey = doc.id
                                showPdfImporter = true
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
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("KYC Documents")
        .task {
            if let boot = try? await DriverApiClient.shared.get("/driver/bootstrap") {
                session.applyBootstrap(boot, refreshDuty: false)
            }
        }
        .photosPicker(isPresented: $showLibraryPicker, selection: $selectedItem, matching: .images)
        .onChange(of: selectedItem) { _, item in
            guard let item, let key = activePickerDocKey else { return }
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                await MainActor.run {
                    self.selectedItem = nil
                }
                if let data {
                    await uploadKycDocument(docKey: key, fileData: data, isPdf: false, originalFileName: nil)
                }
            }
        }
        .fileImporter(
            isPresented: $showPdfImporter,
            allowedContentTypes: [.pdf, .image],
            allowsMultipleSelection: false
        ) { result in
            guard let key = activePickerDocKey else { return }
            if case .success(let urls) = result, let fileUrl = urls.first {
                Task {
                    let accessed = fileUrl.startAccessingSecurityScopedResource()
                    defer { if accessed { fileUrl.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: fileUrl) {
                        let isPdf = fileUrl.pathExtension.lowercased() == "pdf"
                        await uploadKycDocument(
                            docKey: key,
                            fileData: data,
                            isPdf: isPdf,
                            originalFileName: fileUrl.lastPathComponent
                        )
                    }
                }
            }
        }
        .fullScreenCover(item: $activeCameraDoc) { doc in
            DriverCameraStudioSheet(
                title: doc.title,
                mode: .photoOnly
            ) { media in
                if case .photo(let data) = media {
                    Task {
                        await uploadKycDocument(docKey: doc.id, fileData: data, isPdf: false, originalFileName: nil)
                    }
                }
            }
        }
    }

    private func kycValue(for key: String) -> String {
        switch key {
        case "emirates_id": return session.kycEmiratesId
        case "license": return session.kycLicense
        case "mulkiya": return session.kycMulkiya
        case "police_clearance": return session.kycPoliceClearance
        default: return ""
        }
    }

    private func kycStatusValue(for key: String) -> String {
        switch key {
        case "emirates_id": return session.kycEmiratesIdStatus
        case "license": return session.kycLicenseStatus
        case "mulkiya": return session.kycMulkiyaStatus
        case "police_clearance": return session.kycPoliceClearanceStatus
        default: return ""
        }
    }

    private func kycBadge(for key: String) -> (label: String, color: Color) {
        let rawStatus = kycStatusValue(for: key).lowercased()
        if rawStatus.contains("reject") {
            return ("Rejected", .red)
        }
        if rawStatus.contains("approv") || rawStatus.contains("verif") {
            return ("Approved", .green)
        }
        if rawStatus.contains("submit") || rawStatus.contains("review") || rawStatus.contains("pend") {
            return ("Pending", .orange)
        }
        let hasFile = !kycValue(for: key).isEmpty
        if hasFile {
            let overall = session.kycStatus.lowercased()
            if overall.contains("reject") {
                return ("Rejected", .red)
            }
            if overall.contains("approv") {
                return ("Approved", .green)
            }
            return ("Pending", .orange)
        }
        return ("Required", .secondary)
    }

    /// Uses exact `fileField: "emirates_id"` vs `"license"` so Driving License NEVER overwrites Emirates ID!
    private func uploadKycDocument(docKey: String, fileData: Data, isPdf: Bool, originalFileName: String?) async {
        await MainActor.run {
            self.uploadingDocKey = docKey
            self.statusBanner = nil
            self.errorBanner = nil
        }

        let payloadData: Data = isPdf
            ? fileData
            : driverDownscaleJpegData(fileData, maxDimension: 1280, compressionQuality: 0.82)

        let exactFileField: String = {
            switch docKey {
            case "emirates_id": return "emirates_id"
            case "license": return "license"
            default: return docKey
            }
        }()
        let ext = isPdf ? "pdf" : "jpg"
        let mime = isPdf ? "application/pdf" : "image/jpeg"
        let resolvedName = (originalFileName?.isEmpty == false)
            ? originalFileName!
            : "\(docKey)_\(Int(Date().timeIntervalSince1970)).\(ext)"

        do {
            var res: [String: Any]
            do {
                res = try await DriverAPIClient.shared.uploadMultipart(
                    "/driver/kyc",
                    fields: [
                        "document_type": docKey,
                        "type": docKey
                    ],
                    fileField: exactFileField,
                    fileName: resolvedName,
                    mimeType: mime,
                    fileData: payloadData
                )
            } catch {
                // Only fallback to `"file"` for supplementary docs (`mulkiya` / `police_clearance`), NEVER for `emirates_id` or `license`
                if docKey != "emirates_id" && docKey != "license" {
                    res = try await DriverAPIClient.shared.uploadMultipart(
                        "/driver/kyc",
                        fields: [
                            "document_type": docKey,
                            "type": docKey
                        ],
                        fileField: "file",
                        fileName: resolvedName,
                        mimeType: mime,
                        fileData: payloadData
                    )
                } else {
                    throw error
                }
            }

            let hasNoErrors = res["errors"] == nil && res["error"] == nil
            let statusOk = (res["status"] as? Bool != false) && (res["ok"] as? Bool != false)
            guard hasNoErrors && statusOk else {
                let msg = res.string("message", fallback: res.string("error", fallback: "Could not upload KYC document. Please retry."))
                throw DriverApiError.message(msg, 422)
            }
            let d = res.dict("data") ?? res
            let kycDict = res.dict("kyc") ?? d.dict("kyc") ?? [:]
            let fallbackStamp = "uploaded_\(Int(Date().timeIntervalSince1970))"
            let urlKey = "\(docKey)_url"
            let uploadedUrl = kycDict.string(urlKey, fallback: res.string(urlKey, fallback: d.string("url", fallback: res.string("url", fallback: fallbackStamp))))
            let overallKyc = res.string("kyc_status", fallback: d.string("kyc_status"))
            let eidStatus = res.string("emirates_id_status", fallback: kycDict.string("emirates_id_status"))
            let licStatus = res.string("license_status", fallback: kycDict.string("license_status"))
            let mulStatus = res.string("mulkiya_status", fallback: kycDict.string("mulkiya_status"))
            let polStatus = res.string("police_clearance_status", fallback: kycDict.string("police_clearance_status", fallback: res.string("clearance_status")))

            await MainActor.run {
                if !overallKyc.isEmpty { session.kycStatus = overallKyc }
                if !eidStatus.isEmpty { session.kycEmiratesIdStatus = eidStatus }
                if !licStatus.isEmpty { session.kycLicenseStatus = licStatus }
                if !mulStatus.isEmpty { session.kycMulkiyaStatus = mulStatus }
                if !polStatus.isEmpty { session.kycPoliceClearanceStatus = polStatus }
                switch docKey {
                case "emirates_id":
                    session.kycEmiratesId = uploadedUrl.isEmpty ? fallbackStamp : uploadedUrl
                    if session.kycEmiratesIdStatus.isEmpty { session.kycEmiratesIdStatus = "Pending" }
                case "license":
                    session.kycLicense = uploadedUrl.isEmpty ? fallbackStamp : uploadedUrl
                    if session.kycLicenseStatus.isEmpty { session.kycLicenseStatus = "Pending" }
                case "mulkiya":
                    session.kycMulkiya = uploadedUrl.isEmpty ? fallbackStamp : uploadedUrl
                    if session.kycMulkiyaStatus.isEmpty { session.kycMulkiyaStatus = "Pending" }
                case "police_clearance":
                    session.kycPoliceClearance = uploadedUrl.isEmpty ? fallbackStamp : uploadedUrl
                    if session.kycPoliceClearanceStatus.isEmpty { session.kycPoliceClearanceStatus = "Pending" }
                default: break
                }
                session.persistProfileFields()
                self.uploadingDocKey = nil
                self.statusBanner = "\(docKey.replacingOccurrences(of: "_", with: " ").capitalized) uploaded for UAE Fleet verification!"
            }
        } catch {
            await MainActor.run {
                self.uploadingDocKey = nil
                self.errorBanner = error.localizedDescription
            }
        }
    }
}

// MARK: - Tile 11: Appearance & Biometric Quick Unlock Settings
struct DriverAppearanceSettingsView: View {
    @EnvironmentObject private var session: DriverSessionStore
    @EnvironmentObject private var theme: DriverThemeManager

    var body: some View {
        Form {
            Section("Color Scheme") {
                Picker("Theme Mode", selection: $theme.mode) {
                    Text("System").tag(0)
                    Text("Light").tag(1)
                    Text("Dark").tag(2)
                }
                .pickerStyle(.segmented)
            }

            Section("Security & Session Unlock") {
                Toggle(isOn: Binding(
                    get: { session.biometricEnabled },
                    set: { session.setBiometricEnabled($0) }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Face ID / Biometric Quick Unlock")
                            .font(.subheadline.weight(.medium))
                        Text("Includes 1-hour active shift keep-alive so active road navigation isn't interrupted.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(DriverPalette.navBlue)
            }
        }
        .navigationTitle("Appearance & Security")
    }
}

// MARK: - Tile 12: Safety, Dispatch SOS & Account Compliance
struct DriverSafetyAndSosView: View {
    @EnvironmentObject private var session: DriverSessionStore
    @State private var showDeleteConfirm = false
    @State private var deleteRequested = false
    @State private var deleteErrorMessage: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                // Emergency Dispatch Card
                VStack(alignment: .leading, spacing: 12) {
                    Label("24/7 UAE Fleet Emergency & SOS", systemImage: "sos.circle.fill")
                        .font(.headline.bold())
                        .foregroundStyle(DriverPalette.danger)

                    Text("Need urgent roadside dispatch support, specialist handover assistance, or client gate access help? Call our 24/7 Dubai Operations Desk directly.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    DriverPrimaryButton(title: "Call Fleet Dispatch (+971 50 985 1706)", icon: "phone.fill") {
                        if let url = URL(string: "tel://+971509851706") {
                            UIApplication.shared.open(url)
                        }
                    }

                    DriverSecondaryButton(title: "Message Dispatch on WhatsApp", icon: "message.fill", tint: DriverPalette.emerald) {
                        if let url = URL(string: "https://wa.me/971509851706") {
                            UIApplication.shared.open(url)
                        }
                    }
                }
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 16))

                // Quick Link to Time Off & Holidays
                NavigationLink {
                    DriverTimeOffView()
                } label: {
                    DriverMeMenuRow(
                        icon: "sun.max.fill",
                        tint: DriverPalette.amber,
                        title: "Schedule Rest / Time Off",
                        subtitle: "Submit single day off or holiday leave"
                    )
                    .background(DriverTheme.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(DriverTheme.border, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)

                // Account Deletion Compliance Section
                VStack(alignment: .leading, spacing: 8) {
                    Text("Data & Account Privacy")
                        .font(.subheadline.bold())
                    Text("Permanently delete your Lipslay Driver account, clear cached dispatch trips, and sign out immediately.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let deleteErrorMessage {
                        Text(deleteErrorMessage)
                            .font(.caption.bold())
                            .foregroundStyle(DriverPalette.danger)
                    }
                    Button(role: .destructive) {
                        showDeleteConfirm = true
                    } label: {
                        HStack {
                            if deleteRequested {
                                ProgressView()
                                    .padding(.trailing, 6)
                            }
                            Label("Delete Account", systemImage: "trash.fill")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(DriverPalette.danger)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                    }
                    .disabled(deleteRequested)
                }
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Safety & SOS")
        .alert("Delete Driver Account?", isPresented: $showDeleteConfirm) {
            Button("Delete Account & Sign Out", role: .destructive) {
                deleteRequested = true
                deleteErrorMessage = nil
                Task {
                    await MainActor.run {
                        DriverQueueRealtime.shared.disconnect()
                        DriverIncomingCallWatcher.shared.stopWatching()
                    }
                    do {
                        try await session.deleteAccountAndSignOut()
                    } catch {
                        await MainActor.run {
                            deleteRequested = false
                            deleteErrorMessage = error.localizedDescription
                        }
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Are you sure you want to permanently delete your Lipslay Driver account and sign out?")
        }
    }
}

private struct DriverAnalyticsChartPoint: Identifiable {
    let id: Int
    let label: String
    let value: Double
}

// MARK: - Tile 2: Shift Summary, Wallet Top-Up & Performance Bonus (`DriverEarningsView`)
struct DriverEarningsView: View {
    @EnvironmentObject private var session: DriverSessionStore
    @State private var balance: Double = 0.0
    @State private var transactions: [DriverJSON] = []
    @State private var contract: DriverJSON?
    @State private var analytics: DriverJSON?
    @State private var isBuyingContract = false
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var activeCheckoutPurpose: DriverCheckoutPurpose?

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                // Wallet Balance + Top-Up + Withdraw Actions
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Wallet & Shift Balance")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(DriverMoney.format(balance))
                                .font(.system(size: 28, weight: .bold, design: .rounded))
                        }
                        Spacer()
                        Button {
                            activeCheckoutPurpose = .walletTopUp(amount: 100.0)
                        } label: {
                            Label("Top Up", systemImage: "plus.circle.fill")
                                .font(.caption.bold())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(DriverPalette.emerald)
                                .clipShape(Capsule())
                        }
                    }

                    HStack(spacing: 8) {
                        ForEach([50.0, 100.0, 250.0, 500.0], id: \.self) { preset in
                            Button {
                                activeCheckoutPurpose = .walletTopUp(amount: preset)
                            } label: {
                                Text("+AED \(Int(preset))")
                                    .font(.caption2.bold())
                                    .foregroundStyle(DriverPalette.navBlue)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background(DriverPalette.navBlue.opacity(0.10))
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    NavigationLink {
                        DriverWithdrawView()
                    } label: {
                        HStack {
                            Image(systemName: "arrow.up.right.circle.fill")
                            Text("Withdraw Funds / Shift Payout")
                                .font(.caption.bold())
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2.bold())
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(DriverPalette.navBlue)
                        .clipShape(RoundedRectangle(cornerRadius: 11))
                    }
                }
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 16))

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption.bold())
                        .foregroundStyle(DriverPalette.danger)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                // Driver Analytics Summary
                if let analytics {
                    let completedVal = analytics.int("completed_orders", fallback: analytics.int("completed"))
                    let onTimeVal = analytics.int("on_time_rate", fallback: 0)
                    let ratingVal = analytics.double("rating", fallback: 0.0)
                    let ratingDisplay = ratingVal > 0 ? String(format: "%.1f ★", ratingVal) : "—"
                    let chartPoints = Self.parseChartPoints(from: analytics)

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Performance Analytics")
                            .font(.subheadline.bold())
                        HStack(spacing: 10) {
                            DriverMeStatTile(label: "Completed", value: "\(completedVal)", tint: DriverPalette.emerald)
                            DriverMeStatTile(label: "On-Time", value: "\(onTimeVal)%", tint: DriverPalette.navBlue)
                            DriverMeStatTile(label: "Rating", value: ratingDisplay, tint: DriverPalette.amber)
                        }

                        if !chartPoints.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Trip & Shift Trend")
                                    .font(.caption.bold())
                                    .foregroundStyle(.secondary)
                                Chart(chartPoints) { point in
                                    BarMark(
                                        x: .value("Day", point.label),
                                        y: .value("Count", point.value)
                                    )
                                    .foregroundStyle(DriverPalette.navBlue.opacity(0.65))
                                    .cornerRadius(4)

                                    LineMark(
                                        x: .value("Day", point.label),
                                        y: .value("Count", point.value)
                                    )
                                    .foregroundStyle(DriverPalette.emerald)
                                    .interpolationMethod(.catmullRom)
                                    .symbol(.circle)
                                }
                                .frame(height: 150)
                            }
                            .padding(.top, 4)
                        }
                    }
                    .padding(16)
                    .background(DriverTheme.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(DriverTheme.border, lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                // Trip Activity Logs List
                VStack(alignment: .leading, spacing: 10) {
                    Text("Trip & Wallet Activity Ledger")
                        .font(.subheadline.bold())

                    if isLoading && transactions.isEmpty {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding()
                    } else if transactions.isEmpty {
                        Text("No trip logs yet. Completed trip credits and wallet top-ups appear here.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                    } else {
                        ForEach(Array(transactions.enumerated()), id: \.offset) { _, txn in
                            let amt = txn.double("amount")
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(txn.string("type", fallback: "Trip Log"))
                                        .font(.subheadline.weight(.semibold))
                                    let desc = txn.string("description")
                                    if !desc.isEmpty {
                                        Text(desc)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Text((amt >= 0 ? "+" : "") + DriverMoney.format(amt))
                                    .font(.subheadline.bold())
                                    .foregroundStyle(amt >= 0 ? DriverPalette.emerald : DriverPalette.danger)
                            }
                            .padding(.vertical, 6)
                            Divider()
                        }
                    }
                }
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Shift Summary")
        .sheet(item: $activeCheckoutPurpose) { purpose in
            DriverUniversalCheckoutSheet(purpose: purpose) {
                loadEarnings()
            }
            .environmentObject(DriverSessionStore.shared)
            .environment(DriverAuthStore.shared)
        }
        .onAppear {
            loadEarnings()
        }
    }

    private static func parseChartPoints(from analytics: DriverJSON) -> [DriverAnalyticsChartPoint] {
        let dataObj = analytics.object("data")
        let rawList: [DriverJSON] = {
            let c1 = analytics.array("chartData")
            if !c1.isEmpty { return c1 }
            let c2 = analytics.array("daily_stats")
            if !c2.isEmpty { return c2 }
            if let dataObj {
                let c3 = dataObj.array("chartData")
                if !c3.isEmpty { return c3 }
                let c4 = dataObj.array("daily_stats")
                if !c4.isEmpty { return c4 }
            }
            return []
        }()

        return rawList.enumerated().map { idx, item in
            let rawLabel = item.string(
                "label",
                fallback: item.string("day", fallback: item.string("date", fallback: item.string("name", fallback: "D\(idx + 1)")))
            )
            let shortLabel: String
            if rawLabel.count >= 10 && rawLabel.contains("-") {
                shortLabel = String(rawLabel.suffix(5))
            } else {
                shortLabel = rawLabel
            }
            let val = item.double(
                "trips",
                fallback: item.double(
                    "completed",
                    fallback: item.double(
                        "completed_orders",
                        fallback: item.double(
                            "count",
                            fallback: item.double("earnings", fallback: item.double("amount", fallback: item.double("value", fallback: 0.0)))
                        )
                    )
                )
            )
            return DriverAnalyticsChartPoint(id: idx, label: shortLabel, value: val)
        }
    }

    private func loadEarnings() {
        isLoading = true
        errorMessage = nil
        balance = session.walletBalance
        Task {
            let uid = session.userId
            if let wRes = try? await DriverApiClient.shared.get("/account/wallet") {
                let d = wRes.object("data") ?? wRes
                let liveBal = d.double("balance", fallback: wRes.double("wallet_balance", fallback: -1))
                if liveBal >= 0 {
                    await MainActor.run {
                        self.balance = liveBal
                        session.setWalletBalance(liveBal)
                    }
                }
            }
            if let txRes = try? await DriverApiClient.shared.get("/getTransactions?user_id=\(uid)") {
                let list = txRes.array("transactions").isEmpty ? txRes.array("data") : txRes.array("transactions")
                let sum = list.reduce(0.0) { $0 + $1.double("amount") }
                await MainActor.run {
                    self.transactions = list
                    if self.balance == 0 {
                        let computed = txRes.double("total_balance", fallback: sum)
                        self.balance = computed
                        session.setWalletBalance(computed)
                    }
                }
            }
            if let bonusRes = try? await DriverApiClient.shared.get("/driver/performance-bonus") {
                await MainActor.run {
                    self.contract = bonusRes.object("contract") ?? bonusRes.object("data")
                }
            } else if let fallbackBonus = try? await DriverApiClient.shared.get("/getPerformanceBonus?user_id=\(uid)") {
                await MainActor.run {
                    self.contract = fallbackBonus.object("contract")
                }
            }
            if let anRes = try? await DriverApiClient.shared.get("/driver/analytics") {
                await MainActor.run {
                    self.analytics = anRes
                }
            }
            await MainActor.run {
                self.isLoading = false
            }
        }
    }

    private func buyPerformanceBonusContract() {
        guard !isBuyingContract && balance >= 100.0 else { return }
        let previousBalance = balance
        let previousContract = contract
        balance = max(0.0, balance - 100.0)
        session.setWalletBalance(balance)
        let optimistic = DriverJSON([
            "status": "active",
            "invested_amount": 100.0,
            "target_withdrawal": 200.0,
            "current_withdrawn": 0.0
        ])
        contract = optimistic
        isBuyingContract = true

        Task {
            let uid = session.userId
            do {
                let res: DriverJSON
                if let primary = try? await DriverApiClient.shared.post("/driver/performance-bonus/buy", body: ["user_id": uid]) {
                    res = primary
                } else {
                    res = try await DriverApiClient.shared.post("/buyPerformanceBonus", body: ["user_id": uid])
                }
                await MainActor.run {
                    self.contract = res.object("contract") ?? optimistic
                    self.isBuyingContract = false
                }
            } catch {
                await MainActor.run {
                    self.balance = previousBalance
                    session.setWalletBalance(previousBalance)
                    self.contract = previousContract
                    self.errorMessage = error.localizedDescription
                    self.isBuyingContract = false
                }
            }
        }
    }
}

// MARK: - Tile 3: Withdraw Screen (`GET/POST /driver/withdraw` fallback `/withdraw` + Cash empty account_detail support)
struct DriverWithdrawView: View {
    @EnvironmentObject private var session: DriverSessionStore
    @State private var availableBalance: Double = 0.0
    @State private var methods: [String] = ["Bank Transfer", "Cash Payout"]
    @State private var selectedMethod: String = "Bank Transfer"
    @State private var amount: String = ""
    @State private var accountDetail: String = ""
    @State private var history: [DriverJSON] = []
    @State private var feedbackMessage: String?
    @State private var errorMessage: String?
    @State private var isSubmitting = false

    private var isCashSelected: Bool {
        selectedMethod.lowercased().contains("cash")
    }

    private var isSubmitDisabled: Bool {
        let trimmedAmt = amount.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let val = Double(trimmedAmt), val.isFinite, val > 0, val <= availableBalance, !selectedMethod.isEmpty else {
            return true
        }
        // LOCK-171: Allow empty `account_detail` when method contains `"cash"`
        if !isCashSelected && accountDetail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return false
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Available Payout Balance")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(DriverMoney.format(availableBalance))
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 16))

                VStack(alignment: .leading, spacing: 12) {
                    Text("Payout Method")
                        .font(.subheadline.bold())

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(methods, id: \.self) { m in
                                Button {
                                    selectedMethod = m
                                } label: {
                                    Text(m)
                                        .font(.caption.bold())
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(selectedMethod == m ? DriverPalette.navBlue : Color(.tertiarySystemGroupedBackground))
                                        .foregroundStyle(selectedMethod == m ? .white : .primary)
                                        .clipShape(Capsule())
                                }
                            }
                        }
                    }

                    TextField("Withdrawal Amount (AED)", text: $amount)
                        .keyboardType(.decimalPad)
                        .padding(12)
                        .background(Color(.tertiarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                    TextField(
                        isCashSelected ? "Office pickup note (optional for Cash)" : "UAE IBAN / Bank Account Details",
                        text: $accountDetail
                    )
                    .padding(12)
                    .background(Color(.tertiarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                    if let feedbackMessage {
                        Text(feedbackMessage)
                            .font(.caption.bold())
                            .foregroundStyle(DriverPalette.emerald)
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption.bold())
                            .foregroundStyle(DriverPalette.danger)
                    }

                    DriverPrimaryButton(
                        title: isSubmitting ? "Submitting…" : "Request Payout",
                        icon: "arrow.up.right.circle.fill",
                        isLoading: isSubmitting,
                        disabled: isSubmitDisabled,
                        useNavy: true
                    ) {
                        submitWithdrawal()
                    }
                }
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 16))

                VStack(alignment: .leading, spacing: 10) {
                    Text("Payout History")
                        .font(.subheadline.bold())
                    if history.isEmpty {
                        Text("No withdrawal requests yet.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(history.enumerated()), id: \.offset) { _, w in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(w.string("payment_method", fallback: "Payout")) · \(w.string("status", fallback: "Pending"))")
                                        .font(.subheadline.weight(.semibold))
                                    Text(DriverMoney.format(w.double("amount")))
                                        .font(.caption.bold())
                                        .foregroundStyle(DriverPalette.emerald)
                                }
                                Spacer()
                                Text(String(w.string("created_at").prefix(16)))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                            Divider()
                        }
                    }
                }
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Withdraw")
        .onAppear {
            loadWithdrawData()
        }
    }

    private func loadWithdrawData() {
        availableBalance = session.walletBalance
        let uid = session.userId
        Task {
            var loadedPrimary = false
            if let pm = try? await DriverApiClient.shared.get("/getWithdrawPaymentMethods?user_id=\(uid)") {
                loadedPrimary = true
                let bal = pm.double("total_balance", fallback: session.walletBalance)
                let rawArr = (pm.raw["payment_methods"] as? [String])?.filter { !$0.isEmpty } ?? []
                await MainActor.run {
                    self.availableBalance = bal
                    if !rawArr.isEmpty {
                        self.methods = rawArr
                        if !rawArr.contains(self.selectedMethod) {
                            self.selectedMethod = rawArr[0]
                        }
                    }
                }
            }
            if let w = try? await DriverApiClient.shared.get("/getWithdraws?user_id=\(uid)") {
                loadedPrimary = true
                await MainActor.run {
                    self.history = w.array("withdraws").isEmpty ? w.array("data") : w.array("withdraws")
                }
            }
            if !loadedPrimary, let fallback = try? await DriverApiClient.shared.get("/driver/withdraw") {
                let d = fallback.object("data") ?? fallback
                let bal = d.double("available_balance", fallback: d.double("total_balance", fallback: session.walletBalance))
                let rawArr = (d.raw["payment_methods"] as? [String])?.filter { !$0.isEmpty } ?? []
                let list = d.array("withdraws").isEmpty ? d.array("history") : d.array("withdraws")
                await MainActor.run {
                    self.availableBalance = bal
                    if !rawArr.isEmpty {
                        self.methods = rawArr
                        if !rawArr.contains(self.selectedMethod) {
                            self.selectedMethod = rawArr[0]
                        }
                    }
                    if !list.isEmpty {
                        self.history = list
                    }
                }
            }
        }
    }

    private func submitWithdrawal() {
        isSubmitting = true
        feedbackMessage = nil
        errorMessage = nil
        let uid = session.userId
        let trimmedAmount = amount.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAccount = accountDetail.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalDetail = (isCashSelected && trimmedAccount.isEmpty) ? "Cash Payout" : trimmedAccount

        let payload: [String: Any] = [
            "user_id": uid,
            "amount": trimmedAmount,
            "payment_method": selectedMethod,
            "method": selectedMethod,
            "account_detail": finalDetail
        ]

        Task {
            do {
                let res: DriverJSON
                do {
                    res = try await DriverApiClient.shared.post("/withdraw", body: payload)
                } catch let DriverApiError.message(_, code) where code == 404 {
                    res = try await DriverApiClient.shared.post("/driver/withdraw", body: payload)
                }
                await MainActor.run {
                    self.feedbackMessage = res.string("msg", fallback: res.string("message", fallback: "Payout request submitted!"))
                    self.amount = ""
                    self.accountDetail = ""
                    self.isSubmitting = false
                    loadWithdrawData()
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                    self.isSubmitting = false
                }
            }
        }
    }
}

// MARK: - Tile 4: My Availability Slots (`MySlotsScreen` Parity + Error Rollback + Per-Day `+ Add`)
struct DriverSlotsView: View {
    @EnvironmentObject private var session: DriverSessionStore
    @State private var slots: [DriverJSON] = []
    @State private var selectedIds: Set<Int> = []
    @State private var pendingIds: Set<Int> = []
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    @State private var showAddSheet = false
    @State private var editingId: Int = 0
    @State private var newDay: String = "General"
    @State private var newStart: String = "09:00"
    @State private var newEnd: String = "18:00"
    @State private var newSeat: String = "1"
    @State private var newDate: String = ""

    @State private var showCopySheet = false
    @State private var copyFromDay: String = "Monday"
    @State private var copyTargetDays: Set<String> = []

    private let dayOrder = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "General", "Specific"]
    private let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    var body: some View {
        List {
            if let statusMessage {
                Section {
                    Text(statusMessage)
                        .font(.caption.bold())
                        .foregroundStyle(DriverPalette.emerald)
                }
            }
            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .font(.caption.bold())
                        .foregroundStyle(DriverPalette.danger)
                }
            }

            Section {
                Button {
                    openAddSlot(forDay: "General")
                } label: {
                    Label("Add Custom Time Slot", systemImage: "plus.circle.fill")
                        .font(.subheadline.bold())
                }

                Button {
                    copyTargetDays = []
                    showCopySheet = true
                } label: {
                    Label("Copy Day Schedule Across Week", systemImage: "doc.on.doc.fill")
                        .font(.subheadline)
                }
            }

            ForEach(dayOrder, id: \.self) { day in
                let daySlots = slots.filter { s in
                    let t = s.string("type", fallback: s.string("day", fallback: s.string("name", fallback: "General")))
                    return t.caseInsensitiveCompare(day) == .orderedSame
                }
                Section {
                    if daySlots.isEmpty {
                        Text("No slots configured — tap + Add above")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(driverStableRows(daySlots) { slot in
                            let sid = slot.int("id")
                            return sid > 0 ? "\(day)_\(sid)" : "\(day)_\(slot.string("time_start"))_\(slot.string("time_end"))_\(slot.string("date"))"
                        }) { row in
                            let s = row.element
                            let sid = s.int("id")
                            let isMine = (session.userId > 0 && s.int("owner_user_id") == session.userId) || s.bool("is_custom")
                            let label = s.string("name", fallback: "\(s.string("time_start")) - \(s.string("time_end"))")
                            let seat = s.int("seat", fallback: 1)

                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(DriverSlotFormatter.formatSlotWithAmPm(label))
                                        .font(.subheadline.weight(isMine ? .semibold : .regular))
                                    if pendingIds.contains(sid) {
                                        Text("Pending approval")
                                            .font(.caption2)
                                            .foregroundStyle(DriverPalette.coral)
                                    }
                                    Text("Capacity: \(seat) seat(s)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if isMine {
                                    Button {
                                        editingId = sid
                                        newDay = s.string("type", fallback: day)
                                        newStart = s.string("time_start", fallback: "09:00")
                                        newEnd = s.string("time_end", fallback: "18:00")
                                        newSeat = "\(seat)"
                                        newDate = s.string("date")
                                        showAddSheet = true
                                    } label: {
                                        Image(systemName: "pencil")
                                            .foregroundStyle(DriverPalette.navBlue)
                                    }
                                    .buttonStyle(.plain)
                                    .padding(.trailing, 6)

                                    Button(role: .destructive) {
                                        deleteSlot(sid)
                                    } label: {
                                        Image(systemName: "trash")
                                            .foregroundStyle(DriverPalette.coral)
                                    }
                                    .buttonStyle(.plain)
                                    .padding(.trailing, 6)
                                }

                                Toggle("", isOn: Binding(
                                    get: { selectedIds.contains(sid) },
                                    set: { on in
                                        toggleSlotWithRollback(slotId: sid, turnOn: on)
                                    }
                                ))
                                .labelsHidden()
                                .tint(DriverPalette.navBlue)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text(day == "General" ? "Any Day (General)" : (day == "Specific" ? "Specific Dates" : day))
                        Spacer()
                        Button {
                            openAddSlot(forDay: day)
                        } label: {
                            Label("Add", systemImage: "plus")
                                .font(.caption2.bold())
                                .foregroundStyle(DriverPalette.navBlue)
                                .textCase(nil)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .navigationTitle("My Availability")
        .sheet(isPresented: $showAddSheet) {
            NavigationStack {
                Form {
                    Section("Slot Schedule") {
                        Picker("Day / Type", selection: $newDay) {
                            ForEach(dayOrder, id: \.self) { d in
                                Text(d).tag(d)
                            }
                        }
                        TextField("Start Time (HH:MM)", text: $newStart)
                        TextField("End Time (HH:MM)", text: $newEnd)
                        TextField("Seat Capacity", text: $newSeat)
                            .keyboardType(.numberPad)
                        if newDay == "Specific" {
                            TextField("Date (YYYY-MM-DD)", text: $newDate)
                        }
                    }
                    Section {
                        DriverPrimaryButton(title: editingId > 0 ? "Update Slot" : "Save Custom Slot", icon: "checkmark.circle.fill", useNavy: true) {
                            saveCustomSlot()
                        }
                    }
                }
                .navigationTitle(editingId > 0 ? "Edit Time Slot" : "Add Time Slot")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showAddSheet = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showCopySheet) {
            NavigationStack {
                Form {
                    Section("Copy From") {
                        Picker("Source Day", selection: $copyFromDay) {
                            ForEach(weekdays, id: \.self) { d in
                                Text(d).tag(d)
                            }
                        }
                    }
                    Section("Apply To Days") {
                        ForEach(weekdays.filter { $0 != copyFromDay }, id: \.self) { d in
                            Toggle(d, isOn: Binding(
                                get: { copyTargetDays.contains(d) },
                                set: { on in
                                    if on { copyTargetDays.insert(d) } else { copyTargetDays.remove(d) }
                                }
                            ))
                        }
                        Button("Select All Other Days") {
                            copyTargetDays = Set(weekdays.filter { $0 != copyFromDay })
                        }
                    }
                    Section {
                        DriverPrimaryButton(title: "Copy Schedule", icon: "doc.on.doc.fill", disabled: copyTargetDays.isEmpty, useNavy: true) {
                            copySchedule()
                        }
                    }
                }
                .navigationTitle("Copy Schedule")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showCopySheet = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .onAppear {
            loadSlots()
        }
    }

    private func openAddSlot(forDay day: String) {
        editingId = 0
        newDay = day
        newStart = "09:00"
        newEnd = "18:00"
        newSeat = "1"
        newDate = day == "Specific" ? DriverSlotFormatter.todayUaeString() : ""
        showAddSheet = true
    }

    private func loadSlots() {
        Task {
            do {
                let res = try await DriverApiClient.shared.get("/driver/time-slots")
                applySlotsResponse(res)
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func applySlotsResponse(_ res: DriverJSON) {
        let list = res.array("time_slots").isEmpty ? res.array("slots") : res.array("time_slots")
        let mineInts = (res.raw["mine"] as? [Int]) ?? (res.raw["selected_ids"] as? [Int]) ?? []
        let pendingInts = (res.raw["pending"] as? [Int]) ?? []
        Task { @MainActor in
            self.slots = list
            self.selectedIds = Set(mineInts)
            self.pendingIds = Set(pendingInts)
        }
    }

    private func toggleSlotWithRollback(slotId: Int, turnOn: Bool) {
        let previous = selectedIds
        errorMessage = nil
        if turnOn {
            selectedIds.insert(slotId)
        } else {
            selectedIds.remove(slotId)
        }
        let ids = Array(selectedIds)

        Task {
            do {
                _ = try await DriverApiClient.shared.post("/driver/time-slots", body: ["time_slot_ids": ids, "slot_ids": ids])
                await MainActor.run {
                    self.statusMessage = "Availability saved"
                }
            } catch {
                await MainActor.run {
                    self.selectedIds = previous
                    self.errorMessage = "Could not save slot change: \(error.localizedDescription)"
                }
            }
        }
    }

    private func saveCustomSlot() {
        errorMessage = nil
        let seat = Int(newSeat) ?? 1
        let body: [String: Any] = [
            "user_id": session.userId,
            "type": newDay,
            "time_start": newStart.trimmingCharacters(in: .whitespaces),
            "time_end": newEnd.trimmingCharacters(in: .whitespaces),
            "seat": seat,
            "date": newDate.trimmingCharacters(in: .whitespaces)
        ]
        Task {
            do {
                if editingId > 0 {
                    _ = try await DriverApiClient.shared.put("/driver/time-slots/\(editingId)", body: body)
                } else {
                    _ = try await DriverApiClient.shared.post("/driver/time-slots/custom", body: body)
                }
                await MainActor.run {
                    self.showAddSheet = false
                    self.statusMessage = editingId > 0 ? "Slot updated" : "Custom slot added"
                    loadSlots()
                }
            } catch {
                await MainActor.run {
                    self.showAddSheet = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func deleteSlot(_ id: Int) {
        let previousSlots = slots
        let previousSelected = selectedIds
        slots.removeAll { $0.int("id") == id }
        selectedIds.remove(id)

        Task {
            do {
                _ = try await DriverApiClient.shared.delete("/driver/time-slots/\(id)")
                await MainActor.run {
                    statusMessage = "Slot removed"
                    loadSlots()
                }
            } catch {
                await MainActor.run {
                    slots = previousSlots
                    selectedIds = previousSelected
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func copySchedule() {
        let targets = Array(copyTargetDays)
        errorMessage = nil
        Task {
            do {
                _ = try await DriverApiClient.shared.post("/driver/time-slots/copy", body: ["from": copyFromDay, "to": targets])
                await MainActor.run {
                    showCopySheet = false
                    statusMessage = "Schedule copied across \(targets.count) day(s)"
                    loadSlots()
                }
            } catch {
                await MainActor.run {
                    showCopySheet = false
                    statusMessage = nil
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}

// MARK: - Time Off & Holidays (`LOCK-171` Native DatePickers + Long Leave + Delete + Server-Error Resilience)
struct DriverTimeOffView: View {
    @EnvironmentObject private var session: DriverSessionStore

    @State private var leaveMode: Int = 0 // 0 = Single Day Off, 1 = Multi-Day Leave
    @State private var singleDate: Date = Date()
    @State private var singleStartTime: Date = Date()
    @State private var rangeStartDate: Date = Date()
    @State private var rangeEndDate: Date = Calendar.current.date(byAdding: .day, value: 2, to: Date()) ?? Date()
    @State private var reasonNote: String = ""

    @State private var shortHolidays: [DriverJSON] = []
    @State private var longHolidays: [DriverJSON] = []
    @State private var isLoading = false
    @State private var isSubmitting = false
    @State private var statusMessage: String?
    @State private var submitErrorMessage: String?
    @State private var serverErrorBanner: String?

    private static let uaeDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(identifier: "Asia/Dubai")
        return df
    }()

    private static let uaeTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(identifier: "Asia/Dubai")
        return df
    }()

    var body: some View {
        List {
            // LOCK-171 Server-Error Resilience Banner + Retry
            if let serverErrorBanner {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(DriverPalette.amber)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Holiday Sync Notice")
                                .font(.caption.bold())
                            Text(serverErrorBanner)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Retry") {
                            loadHolidays()
                        }
                        .font(.caption.bold())
                        .foregroundStyle(DriverPalette.navBlue)
                    }
                    .padding(.vertical, 4)
                }
            }

            Section("Request Time Off") {
                Picker("Leave Type", selection: $leaveMode) {
                    Text("Single Day").tag(0)
                    Text("Multi-Day Leave").tag(1)
                }
                .pickerStyle(.segmented)

                if leaveMode == 0 {
                    DatePicker("Day Off Date", selection: $singleDate, displayedComponents: .date)
                    DatePicker("Start Time", selection: $singleStartTime, displayedComponents: .hourAndMinute)
                } else {
                    DatePicker("Start Date", selection: $rangeStartDate, displayedComponents: .date)
                    DatePicker("End Date", selection: $rangeEndDate, in: rangeStartDate..., displayedComponents: .date)
                }

                TextField("Reason / note for Fleet Dispatch (optional)", text: $reasonNote)

                if let statusMessage {
                    Text(statusMessage)
                        .font(.caption.bold())
                        .foregroundStyle(DriverPalette.emerald)
                }

                if let submitErrorMessage {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(DriverPalette.danger)
                        Text(submitErrorMessage)
                            .font(.caption.bold())
                            .foregroundStyle(DriverPalette.danger)
                    }
                }

                DriverPrimaryButton(
                    title: leaveMode == 0 ? "Submit Single Day Off" : "Submit Multi-Day Leave",
                    icon: "calendar.badge.plus",
                    isLoading: isSubmitting,
                    useNavy: true
                ) {
                    if leaveMode == 0 {
                        submitShortHoliday()
                    } else {
                        submitLongHoliday()
                    }
                }
            }

            Section("Scheduled Days Off & Leaves") {
                if isLoading && shortHolidays.isEmpty && longHolidays.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView("Loading schedule…")
                        Spacer()
                    }
                } else if shortHolidays.isEmpty && longHolidays.isEmpty {
                    Text("No upcoming holidays or time off scheduled.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                ForEach(driverStableRows(shortHolidays) { s in
                    let hid = s.int("id")
                    return hid > 0 ? "short_\(hid)" : "short_\(s.string("date"))_\(s.string("time_start"))"
                }) { row in
                    let s = row.element
                    let hid = s.int("id")
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.string("date"))
                                .font(.subheadline.bold())
                            let t = s.string("time_start")
                            Text(t.isEmpty ? "Single Day Off" : "Single Day · From \(t)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            deleteHoliday(id: hid, kind: "short")
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(DriverPalette.danger)
                        }
                        .buttonStyle(.plain)
                    }
                }

                ForEach(driverStableRows(longHolidays) { l in
                    let hid = l.int("id")
                    return hid > 0 ? "long_\(hid)" : "long_\(l.string("date_start", fallback: l.string("start_date")))_\(l.string("date_end", fallback: l.string("end_date")))"
                }) { row in
                    let l = row.element
                    let hid = l.int("id")
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(l.string("date_start", fallback: l.string("start_date"))) → \(l.string("date_end", fallback: l.string("end_date")))")
                                .font(.subheadline.bold())
                            Text("Multi-Day Holiday")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            deleteHoliday(id: hid, kind: "long")
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(DriverPalette.danger)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .navigationTitle("Time Off & Holidays")
        .onAppear {
            loadHolidays()
        }
    }

    private func loadHolidays() {
        isLoading = true
        serverErrorBanner = nil
        let uid = session.userId

        Task {
            do {
                let res = try await DriverApiClient.shared.get("/getHolidays?user_id=\(uid)")
                let d = res.object("data") ?? res
                await MainActor.run {
                    self.shortHolidays = d.array("short_holiday").isEmpty ? d.array("short_holidays") : d.array("short_holiday")
                    self.longHolidays = d.array("long_holiday").isEmpty ? d.array("long_holidays") : d.array("long_holiday")
                    self.isLoading = false
                }
            } catch {
                await MainActor.run {
                    self.serverErrorBanner = "Holiday server is temporarily busy. Your saved schedule is preserved."
                    self.isLoading = false
                }
            }
        }
    }

    private func submitShortHoliday() {
        isSubmitting = true
        statusMessage = nil
        submitErrorMessage = nil
        serverErrorBanner = nil
        let uid = session.userId
        let dateStr = Self.uaeDateFormatter.string(from: singleDate)
        let timeStr = Self.uaeTimeFormatter.string(from: singleStartTime)
        let note = reasonNote.trimmingCharacters(in: .whitespacesAndNewlines)

        Task {
            do {
                let res = try await DriverApiClient.shared.post(
                    "/addShortHoliday",
                    body: [
                        "staff_id": uid,
                        "user_id": uid,
                        "date": dateStr,
                        "time_start": timeStr,
                        "reason": note
                    ]
                )
                let bodyError = res.string("error")
                let statusFalse = (res.raw["ok"] as? Bool == false) || (res.raw["status"] as? Bool == false)
                if statusFalse || !bodyError.isEmpty || res.raw["errors"] != nil {
                    let msg = !bodyError.isEmpty ? bodyError : res.string("message", fallback: "Unable to submit single day off.")
                    throw DriverApiError.message(msg, 422)
                }
                await MainActor.run {
                    self.statusMessage = res.string("success", fallback: res.string("msg", fallback: "Single day off submitted!"))
                    self.reasonNote = ""
                    self.isSubmitting = false
                    loadHolidays()
                }
            } catch {
                await MainActor.run {
                    self.submitErrorMessage = error.localizedDescription
                    self.serverErrorBanner = error.localizedDescription
                    self.isSubmitting = false
                }
            }
        }
    }

    private func submitLongHoliday() {
        isSubmitting = true
        statusMessage = nil
        submitErrorMessage = nil
        serverErrorBanner = nil
        let uid = session.userId
        let note = reasonNote.trimmingCharacters(in: .whitespacesAndNewlines)

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Dubai") ?? .current
        let startDay = cal.startOfDay(for: rangeStartDate)
        let endDay = cal.startOfDay(for: max(rangeStartDate, rangeEndDate))
        let rawDays = (cal.dateComponents([.day], from: startDay, to: endDay).day ?? 0) + 1
        let dayCount = max(1, min(14, rawDays))

        Task {
            var submittedCount = 0
            var failedDays: [String] = []
            var lastErrorMessage: String?

            for offset in 0..<dayCount {
                guard let day = cal.date(byAdding: .day, value: offset, to: startDay) else { continue }
                let dateStr = Self.uaeDateFormatter.string(from: day)
                do {
                    let res = try await DriverApiClient.shared.post(
                        "/addShortHoliday",
                        body: [
                            "staff_id": uid,
                            "user_id": uid,
                            "date": dateStr,
                            "time_start": "00:00",
                            "reason": note
                        ]
                    )
                    let bodyError = res.string("error")
                    let statusFalse = (res.raw["ok"] as? Bool == false) || (res.raw["status"] as? Bool == false)
                    if statusFalse || !bodyError.isEmpty || res.raw["errors"] != nil {
                        lastErrorMessage = !bodyError.isEmpty ? bodyError : res.string("message", fallback: "Request rejected")
                        failedDays.append(dateStr)
                    } else {
                        submittedCount += 1
                    }
                } catch {
                    lastErrorMessage = error.localizedDescription
                    failedDays.append(dateStr)
                }
            }

            await MainActor.run {
                self.isSubmitting = false
                if failedDays.isEmpty && submittedCount == dayCount {
                    self.statusMessage = "Multi-day leave submitted (\(submittedCount) \(submittedCount == 1 ? "day" : "days"))!"
                    self.reasonNote = ""
                    loadHolidays()
                } else if submittedCount > 0 {
                    self.statusMessage = nil
                    let failedList = failedDays.joined(separator: ", ")
                    let detail = lastErrorMessage.map { " (\($0))" } ?? ""
                    let msg = "Submitted \(submittedCount) of \(dayCount) days. Failed days: \(failedList)\(detail)"
                    self.submitErrorMessage = msg
                    self.serverErrorBanner = msg
                    loadHolidays()
                } else {
                    self.statusMessage = nil
                    let failedList = failedDays.joined(separator: ", ")
                    let detail = lastErrorMessage ?? "Unable to submit multi-day leave."
                    let msg = failedList.isEmpty ? detail : "Multi-day leave failed for: \(failedList). \(detail)"
                    self.submitErrorMessage = msg
                    self.serverErrorBanner = msg
                }
            }
        }
    }

    private func deleteHoliday(id: Int, kind: String) {
        guard id > 0 else { return }
        statusMessage = nil
        serverErrorBanner = nil

        Task {
            do {
                _ = try await DriverApiClient.shared.post("/deleteHoliday", body: [
                    "id": id,
                    "holiday_id": id,
                    "type": kind,
                    "user_id": session.userId
                ])
                await MainActor.run {
                    if kind == "short" {
                        shortHolidays.removeAll { $0.int("id") == id }
                    } else {
                        longHolidays.removeAll { $0.int("id") == id }
                    }
                    self.statusMessage = "Time off entry removed"
                    loadHolidays()
                }
            } catch {
                await MainActor.run {
                    self.serverErrorBanner = error.localizedDescription
                }
            }
        }
    }
}
